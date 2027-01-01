import Foundation

// A send completion only says the local TCP stack took a frame. Count frames
// actually received by Android so a large video backlog cannot queue ahead
// of a stop packet. Credits are cumulative, negotiated on this connection only.
struct LANVideoCredits {
    static let capability=Data([0x85,0,0,0,8])+Data("PSVQ0001".utf8)
    private var requested=false,enabled=false,bypass=false
    private var sent:UInt32=0,received:UInt32=0
    private var fps=0
    private var contactUntil:TimeInterval=0
    private var stamps=[TimeInterval](repeating:0,count:16)
    private var samples=[TimeInterval](repeating:.infinity,count:8)
    private var sample=0
    private var lastReceipt:TimeInterval=0

    mutating func begin(refresh:Int=0){
        self=LANVideoCredits()
        requested=true
        if (30...144).contains(refresh){fps=refresh}
    }
    mutating func contact(_ action:UInt8,at now:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        guard fps>0 else{return}
        switch action {
        case 0,1,4:contactUntil=now+0.18
        case 2,3:contactUntil=0
        default:break
        }
    }
    mutating func frame(at now:TimeInterval=ProcessInfo.processInfo.systemUptime){
        guard requested else{return}
        sent &+= 1
        if fps>0 {stamps[Int(sent & 15)]=now}
    }
    @discardableResult mutating func receipt(_ serial:UInt32,at now:TimeInterval=ProcessInfo.processInfo.systemUptime)->Bool {
        guard requested else{return false}
        if !enabled {
            guard serial==0 else{return false}
            enabled=true;return true
        }
        let delta=serial &- received
        guard delta>0,delta<=sent &- received else{return false}
        received=serial;bypass=false
        if fps>0 && sent &- received<16 {
            let elapsed=now-stamps[Int(serial & 15)]
            if elapsed>=0 && elapsed<0.25 {
                if now-lastReceipt>0.6 {sample=0;samples=Array(repeating:.infinity,count:8)}
                lastReceipt=now
                samples[sample & 7]=elapsed
                sample &+= 1
            }
        }
        return true
    }
    func window(priority:Bool,fast:Bool,at now:TimeInterval)->UInt32 {
        if priority{return fast ? 4:2}
        let ceiling:UInt32=fast ? 10:5
        // Cover the observed clean flight time plus two frame periods.
        // A burst on Wi-Fi should not justify permanently growing the queue.
        // Never tighten while measuring a new link, after a stall, or once
        // the gesture ends. Older receivers keep their original budget.
        guard fps>0,now<contactUntil,sample>=4,now-lastReceipt<=0.6,
              let floor=samples.min(),floor.isFinite else{return ceiling}
        // The oldest outstanding frame can already show an RTT increase
        // before the next receipt arrives. Respect its age so a normally
        // paced 144 Hz stream survives a sudden change in network latency.
        let pending=sent &- received
        let age=pending>0 && pending<16 ? max(0,now-stamps[Int((received &+ 1) & 15)]):0
        let flight=UInt32(ceil(max(floor,min(0.25,age))*Double(fps)))
        return min(ceiling,max(fast ? 4:3,flight+2))
    }
    func full(priority:Bool,fast:Bool,at now:TimeInterval=ProcessInfo.processInfo.systemUptime)->Bool{
        enabled && !bypass && sent &- received >= window(priority:priority,fast:fast,at:now)
    }
    // Older peers omit receipts. A late/missing ACK must never freeze video.
    mutating func expire(){bypass=true}
}

/// All frames run inside the paired TLS video connection, after render ACK.
/// The audio worker may wait for the speaker. The network queue never waits
/// for the worker, a packet's playback or a future network callback.
final class LANAudioChannel {
    static let capability=Data([0x85,0,0,0,8])+Data("PSAUD001".utf8)
    static let blockSize=1920
    static let window:UInt32=7
    private enum State {case unavailable, idle, warming, ready, stopping, failed, closed}
    private let gate=NSCondition()
    private var state=State.unavailable
    private var send:((Data)->Void)?
    private var id:UInt32=0, sent:UInt32=0, accepted:UInt32=0
    private var lastACK:TimeInterval=0
    private var firstSound:UInt32=0
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}

    func attach(queue:DispatchQueue,write:@escaping(Data)->Void){
        gate.lock()
        guard state == .unavailable,send==nil else{gate.unlock();return}
        send={ [weak self] data in
            queue.async{ [weak self] in
                guard let self else{return}
                let ticket=LANTextWire.id(Data(data.dropFirst(5)))
                gate.lock()
                let valid=state != .closed && id==ticket &&
                    (data.first==0x8b || state == .warming || state == .ready)
                gate.unlock()
                if valid {write(data)}
            }
        }
        gate.unlock()
        write(Self.capability)
    }
    var supported:Bool {
        gate.lock();defer{gate.unlock()}
        return state != .unavailable && state != .closed
    }
    func close(){
        gate.lock();defer{gate.unlock()}
        state = .closed;send=nil;gate.broadcast()
    }
    static func frame(_ kind:UInt8,_ id:UInt32,_ sequence:UInt32?=nil,_ block:Data=Data())->Data{
        var out=Data([kind])
        func add(_ value:UInt32){var n=value.bigEndian;withUnsafeBytes(of:&n){out.append(contentsOf:$0)}}
        add(UInt32(4+(sequence==nil ? 0:4)+block.count));add(id)
        if let sequence {add(sequence)}
        out.append(block)
        return out
    }
    // A malformed ACK is isolated from video. Only a matching stream and
    // the next contiguous sequence can advance the bounded sender window.
    func receive(_ body:Data){
        guard body.count==9,let code=body.last else{return}
        let ticket=LANTextWire.id(body),number=LANTextWire.id(Data(body.dropFirst(4)))
        gate.lock();defer{gate.unlock()}
        guard state != .closed,send != nil else{return}
        if ticket==0 {
            if code==0,number==0,state == .unavailable {state = .idle;gate.broadcast()}
            return
        }
        guard ticket==id,state != .idle,state != .unavailable else{return}
        switch code {
        case 1 where state == .warming && number==0:
            state = .ready;lastACK=now
        case 2 where state == .ready:
            guard number>accepted else{return}
            if number != accepted &+ 1 || number>sent {state = .failed}
            else{accepted=number;lastACK=now}
        case 3 where state == .stopping:state = .idle
        case 4:state = .failed
        default:return
        }
        gate.broadcast()
    }
    func open(_ ticket:UInt32,valid:()->Bool)->Bool{
        gate.lock();defer{gate.unlock()}
        guard state == .idle,ticket>0,let send,valid() else{return false}
        id=ticket;sent=0;accepted=0;firstSound=0;state = .warming
        send(Self.frame(0x89,id))
        let until=now+1.6
        while state == .warming && now<until && valid(){
            _=gate.wait(until:Date(timeIntervalSinceNow:0.025))
        }
        return state == .ready && valid()
    }
    func write(_ block:Data,ticket:UInt32,valid:()->Bool)->Bool{
        guard block.count==Self.blockSize else{return false}
        gate.lock();defer{gate.unlock()}
        guard ticket==id,state == .ready,let send,valid() else{return false}
        // Cold confirmation is a silent block. It may trail one large
        // HEVC frame. The Mac remains audible until this barrier has passed.
        guard sent != 0 || !block.contains(where:{$0 != 0}) else{return false}
        let until=now+(sent==0 ? 0.50:0.24)
        while sent-accepted>=Self.window && state == .ready && valid() && now<until {
            _=gate.wait(until:Date(timeIntervalSinceNow:0.012))
        }
        guard state == .ready,valid(),sent<UInt32.max,sent-accepted<Self.window,
              sent==accepted || now-lastACK<0.28 else{return false}
        if sent==accepted {lastACK=now}
        sent+=1
        if firstSound==0,block.contains(where:{$0 != 0}) {firstSound=sent}
        send(Self.frame(0x8a,id,sent,block))
        // The first block is silence. Require real acceptance of that block
        // before allowing any source to be muted or a live sample to leave.
        if sent==1 {
            while accepted==0 && state == .ready && valid() && now<until {
                _=gate.wait(until:Date(timeIntervalSinceNow:0.012))
            }
            return state == .ready && accepted==1 && valid()
        }
        return true
    }
    // Do not block a real-time sender on a second startup barrier.
    // Report playback only after the first non-silent block reached AudioTrack.
    func confirmed(_ ticket:UInt32)->Bool{
        gate.lock();defer{gate.unlock()}
        return state == .ready && id==ticket && firstSound>0 && accepted>=firstSound
    }
    /// May be requested on the main thread. Only the serial worker waits
    /// for the Pad's pause/flush acknowledgment before releasing the tap.
    @discardableResult func stop(_ ticket:UInt32,wait:Bool)->Bool{
        gate.lock();defer{gate.unlock()}
        guard ticket==id,state != .unavailable,state != .closed else{return false}
        if state == .idle{return true}
        if state != .stopping {
            state = .stopping
            send?(Self.frame(0x8b,id))
            gate.broadcast()
        }
        guard wait else{return false}
        let until=now+0.12
        while state == .stopping && now<until {
            _=gate.wait(until:Date(timeIntervalSinceNow:0.01))
        }
        let confirmed=state == .idle
        if state != .closed {state = .idle}
        return confirmed
    }
}
