import Foundation
import Darwin
import Network

/// Deterministic receive-credit cases plus real sockets through LANBridge.
/// No real desktop, capture session, display, paired device or HID is used.
enum WindowChecks {
    static func model(){
        // Exercise the production window at each rate and round-trip time,
        // not a separate formula for the desired result.
        for hz in [60,90,120,144] {
            for roundTrip in [0.003,0.010,0.022,0.035,0.046,0.060] {
                var flow=LANVideoCredits()
                flow.begin(refresh:hz)
                precondition(flow.receipt(0,at:0))
                var acknowledgements=[Double](),index=0
                for frame in 0..<(hz*6){
                    let time=Double(frame)/Double(hz)
                    if frame%4==0 {flow.contact(frame==0 ? 0:1,at:time)}
                    while index<acknowledgements.count,acknowledgements[index]<=time{
                        precondition(flow.receipt(UInt32(index+1),at:acknowledgements[index]))
                        index+=1
                    }
                    precondition(!flow.full(priority:false,fast:hz>60,at:time),
                                 "credit starvation at \(hz) Hz, \(roundTrip)")
                    flow.frame(at:time)
                    acknowledgements.append(time+roundTrip)
                }
                let end=6.0
                let limit=flow.window(priority:false,fast:hz>60,at:end)
                if hz==144 && roundTrip==0.003 {precondition(limit==4)}
                if hz==144 && roundTrip==0.060 {precondition(limit==10)}
                precondition(flow.window(priority:true,fast:hz>60,at:end)==(hz>60 ? 4:2))
                flow.contact(2,at:end)
                precondition(flow.window(priority:false,fast:hz>60,at:end)==(hz>60 ? 10:5))
            }
        }
        // Holding only a rolling minimum RTT starved the first few frames
        // after a path change. Probe a step, a short burst and repeating
        // jitter using the sender's actual hold decision at every frame.
        for hz in [60,90,120,144] {
            for scenario in 0...2 {
                var flow=LANVideoCredits()
                flow.begin(refresh:hz)
                precondition(flow.receipt(0,at:0))
                var receipts=[Double](),i=0
                for frame in 0..<(hz*12) {
                    let now=Double(frame)/Double(hz)
                    if frame%4==0 {flow.contact(frame==0 ? 0:1,at:now)}
                    while i<receipts.count,receipts[i]<=now{
                        precondition(flow.receipt(UInt32(i+1),at:receipts[i]))
                        i+=1
                    }
                    precondition(!flow.full(priority:false,fast:hz>60,at:now))
                    flow.frame(at:now)
                    let delay:Double
                    switch scenario {
                    case 0:delay=frame%240>100 ? 0.045:0.005
                    case 1:delay=frame%60>54 ? 0.032:0.008
                    default:delay=0.006+Double((frame*17)%26)*0.001
                    }
                    receipts.append(max(now+delay,(receipts.last ?? 0)+0.0002))
                }
            }
        }
        print("PASS sender model, 24 steady and 12 changing rate/RTT combinations at 60/90/120/144 Hz, all frames admitted")
    }

    private struct Port {
        let fd:Int32
        let number:UInt16
        init(){
            let descriptor=Darwin.socket(AF_INET,SOCK_STREAM,0)
            var addr=sockaddr_in()
            addr.sin_family=sa_family_t(AF_INET)
            addr.sin_addr.s_addr=UInt32(INADDR_LOOPBACK).bigEndian
            var size=socklen_t(MemoryLayout<sockaddr_in>.size)
            addr.sin_len=UInt8(size)
            withUnsafeMutablePointer(to:&addr) {
                $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
                    precondition(Darwin.bind(descriptor,$0,size)==0 && Darwin.listen(descriptor,1)==0)
                    precondition(Darwin.getsockname(descriptor,$0,&size)==0)
                }
            }
            fd=descriptor
            number=UInt16(bigEndian:addr.sin_port)
        }
        func accept()->Wire{
            var waiting=pollfd(fd:fd,events:Int16(POLLIN),revents:0)
            precondition(Darwin.poll(&waiting,1,3500)==1)
            return Wire(Darwin.accept(fd,nil,nil))
        }
        func close(){Darwin.close(fd)}
    }
    private final class Wire {
        let fd:Int32
        init(_ descriptor:Int32){
            fd=descriptor
            var delay=timeval(tv_sec:3,tv_usec:0)
            var yes:Int32=1
            precondition(setsockopt(fd,IPPROTO_TCP,TCP_NODELAY,&yes,4)==0)
            precondition(setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,4)==0)
            precondition(setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&delay,socklen_t(MemoryLayout<timeval>.size))==0)
            precondition(setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&delay,socklen_t(MemoryLayout<timeval>.size))==0)
        }
        deinit{Darwin.close(fd)}
        func readable(_ ms:Int32)->Bool{
            var waiting=pollfd(fd:fd,events:Int16(POLLIN),revents:0)
            return Darwin.poll(&waiting,1,ms)==1
        }
        func read(_ n:Int)->Data{
            var data=Data(count:n)
            let size=data.withUnsafeMutableBytes{Darwin.recv(fd,$0.baseAddress!,n,MSG_WAITALL)}
            precondition(size==n,"short read \(size) of \(n)")
            return data
        }
        func write(_ data:Data){
            data.withUnsafeBytes { raw in
                var done=0
                while done<raw.count {
                    let n=Darwin.send(fd,raw.baseAddress!.advanced(by:done),raw.count-done,0)
                    precondition(n>0)
                    done+=n
                }
            }
        }
    }

    private static func record(_ number:UInt32)->Data{
        var n=number.bigEndian
        return withUnsafeBytes(of:&n){Data($0)}
    }
    private static func message(_ type:UInt8,_ body:Data)->Data {
        Data([type])+record(UInt32(body.count))+body
    }
    private static func frame(_ number:Int,length:Int=10)->Data {
        var payload=Data(repeating:0,count:length)
        payload.replaceSubrange(1..<5,with:record(UInt32(number)))
        return message(0x82,payload)
    }
    private static func touch(_ action:UInt8)->Data{
        message(3,Data([action,0,1,0,10,0,10]))
    }
    private static func ack(_ number:Int)->Data {message(14,record(UInt32(number)))}

    static func loopback(hz:Int,legacy:Bool=false,stall:Bool=false) {
        let fast=hz>60
        let queue=DispatchQueue(label:"morkside.test.video")
        let source=Port(),destination=Port()
        defer{source.close();destination.close()}
        let options=NWParameters.tcp
        options.requiredInterfaceType = .loopback
        let socket=NWConnection(host:.ipv4(.loopback),port:NWEndpoint.Port(rawValue:destination.number)!,using:options)
        let bridge=LANBridge(pad:socket,port:source.number,queue:queue,highRefresh:fast,
            sent:{_ in },rendered:{},failure:{message in preconditionFailure(message)})
        let gate=LANReturnGate()
        queue.sync {
            bridge.onWiredReady={gate.activate()}
            bridge.onWiredProof={gate.receive($0)}
            socket.start(queue:queue)
            bridge.audio=LANAudioChannel()
            bridge.start()
        }
        let pad=destination.accept()
        let hello=legacy ? Data([1,0,0,0,10,0,1,11,64,7,8,1,53,144,0x82]):
            Data([1,0,0,0,10,0,2,10,0,6,64,1,24,UInt8(hz),0x83])
        pad.write(hello)
        let host=source.accept()
        precondition(host.read(15)==hello)
        let profile=legacy ? Data([2,11,64,7,8,0,1]):Data([1,10,0,6,64,0,1])
        let configuration=message(0x81,profile)+frame(0)
        host.write(configuration)
        precondition(pad.read(configuration.count)==configuration)
        pad.write(message(6,Data()))
        let capabilities=LANVideoCredits.capability+LANAudioChannel.capability
        precondition(pad.read(capabilities.count)==capabilities)
        if legacy {
            precondition(gate.begin()==nil)
        }else{
            precondition(pad.read(LANWire.wiredCapability.count)==LANWire.wiredCapability)
            guard let ticket=gate.begin() else{preconditionFailure("missing USB capability")}
            pad.write(message(LANWire.wiredProof,ReturnChecks.payload(ticket)))
            precondition(ticket.match(ReturnChecks.first))
            // A stale proof must never become an input or host control packet.
            pad.write(message(LANWire.wiredProof,ReturnChecks.payload(ticket)))
            ticket.cancel()
        }
        pad.write(ack(0)+touch(0))
        precondition(host.read(12)==touch(0))
        let start=ProcessInfo.processInfo.systemUptime
        for i in 1...hz {
            let delta=start+Double(i)/Double(hz)-ProcessInfo.processInfo.systemUptime
            if delta>0 {Thread.sleep(forTimeInterval:delta)}
            if i%5==0 {
                pad.write(touch(1))
                precondition(host.read(12)==touch(1))
            }
            // 48,000 bytes per frame is about 55 Mbit/s at 144 Hz.
            let packet=frame(i,length:48_000)
            host.write(packet)
            precondition(pad.read(packet.count)==packet)
            pad.write(ack(i))
        }
        let elapsed=ProcessInfo.processInfo.systemUptime-start
        precondition(elapsed<1.15)
        pad.write(touch(1))
        precondition(host.read(12)==touch(1))
        if !legacy {
            let report=message(11,Data([7,208,1,28,0,2,3,232,0,140]))
            pad.write(report)
            precondition(host.read(report.count)==report)
        }
        var burst=Data()
        for i in 1...16{burst+=frame(hz+i)}
        host.write(burst)
        var reached=0
        while pad.readable(28) && reached<16 {
            reached+=1
            precondition(pad.read(15)==frame(hz+reached))
        }
        let threshold=legacy ? 10:(fast ? 4:3)
        precondition(reached==threshold,"unexpected credit window \(reached), expected \(threshold)")
        if !stall {
            // The UP message must be relayed even while video is held. It
            // restores the original budget immediately, before the next ACK.
            pad.write(touch(2))
            precondition(host.read(12)==touch(2))
            let available=fast ? 10:5
            while reached<available{
                reached+=1
                precondition(pad.read(15)==frame(hz+reached))
            }
            pad.write(ack(hz+reached))
        }
        while reached<16{
            reached+=1
            precondition(pad.read(15)==frame(hz+reached))
            if !stall {pad.write(ack(hz+reached))}
        }
        // A stopped desktop cannot rely on a future frame to release the final one.
        precondition(!pad.readable(12))
        queue.sync{bridge.stop();socket.forceCancel()}
        print(String(format:"PASS loopback v%d %d Hz request, %.1f fps sender, window %d, final 16/16%@",
                     legacy ? 1:2,hz,Double(hz)/elapsed,threshold,stall ? ", missing ACK recovery":""))
    }
}
