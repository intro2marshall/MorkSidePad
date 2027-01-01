import Foundation
import Network
import CoreWLAN

struct WirelessQuality:Equatable {
    static let capability=Data([0x85,0,0,0,8])+Data("PSQOS001".utf8)
    let mac:UInt8,pad:UInt8,pressure:UInt8

    var tier:UInt8 {
        if pressure>=2{return 3}
        if pressure==1{return 2}
        return (mac==24 || pad==24) ? 1:0
    }
    var label:String {
        func band(_ b:UInt8)->String {
            switch b {case 24:return "2.4 GHz";case 50:return "5 GHz";case 60:return "6 GHz"
            case 1:return "以太网";default:return "频段未知"}
        }
        var value="Mac "+band(mac)+" · 平板 "+band(pad)
        if tier==1{value+=" · 节省带宽"}
        if tier>=2{value+=" · 网络拥堵，优先流畅"}
        return value
    }
    static func localBand(_ interface:String)->UInt8 {
        guard let channel=CWWiFiClient.shared().interface(withName:interface)?.wlanChannel() else{return 0}
        switch channel.channelBand {
        case .band2GHz:return 24
        case .band5GHz:return 50
        case .band6GHz:return 60
        default:return 0
        }
    }
}

// Only an authenticated receiver can negotiate a local video session.
// Delivered only after the paired tablet acknowledges a displayed frame.
// Actions stay in this authenticated bridge, not the USB/loopback touch parser.
typealias DesktopCommand=(UInt8, UInt16, Bool, @escaping (UInt8)->Void)->Void
enum LANWire {
    static let lockNotice:UInt8=0x0f
    static let resumeNotice:UInt8=0x10
    static let wiredProof:UInt8=0x11
    static let wiredCapability=Data([0x85,0,0,0,8])+Data("PSUSB001".utf8)
    static let wakeCapability=Data([0x85,0,0,0,8])+Data("PSWAKE01".utf8)
    static let lockCapability=Data([0x85,0,0,0,8])+Data("PSLOCK01".utf8)
    static func desktop(_ body:Data)->UInt8? {
        guard body.count==7 else{return nil}
        let i=body.startIndex,code=body[i+1],count=body[i+2]
        if body[i]==10 && count==1 && (14...16).contains(code){return code}
        guard body[i]==9 && count==5 else{return nil}
        switch code {case 3:return 14;case 4:return 15;case 1:return 16;default:return nil}
    }
    static func desktopNotice(_ mirrored:Bool,_ result:UInt8=0,_ action:UInt8=0)->Data {
        Data([0x85,0,0,0,8,0x50,0x53,0x35,0x47,1,mirrored ? 1:0,result,action])
    }
    static func panel(_ dimensions: Data, withDPI: Bool = true) -> Bool {
        let d = Array(dimensions)
        guard d.count == (withDPI ? 6 : 4) else { return false }
        func field(_ i: Int) -> Int { Int(d[i]) << 8 | Int(d[i + 1]) }
        let width = field(0), height = field(2)
        return (320...4096).contains(width) && (320...4096).contains(height) &&
            width.isMultiple(of: 2) && height.isMultiple(of: 2) && width * height <= 4096 * 2560 &&
            (!withDPI || (70...1000).contains(field(4)))
    }

    static func hello(_ data: Data, highRefresh: Bool = false) -> Bool {
        guard data.count == 15, data.prefix(6).elementsEqual([1,0,0,0,10,0]),
              panel(data.dropFirst(7).prefix(6)) else { return false }
        let d = Array(data)
        switch d[6] {
        case 1:
            // Legacy PadSide had a fixed Xiaomi panel and one HEVC profile.
            let dims = [Int(d[7]) << 8 | Int(d[8]), Int(d[9]) << 8 | Int(d[10])].sorted()
            return dims == [1800,2880] && d[11] == 1 && d[12] == 53 &&
                data.suffix(2).elementsEqual(highRefresh ? [144,0x82] : [60,2])
        case 2:
            // v2 marks every Wi-Fi connection explicitly. An eligible tablet
            // may still choose 60 Hz or lower even in high-refresh mode.
            return (30...(highRefresh ? 144 : 60)).contains(Int(d[13])) &&
                (0x81...0x83).contains(d[14])
        default: return false
        }
    }

    static func size(_ header: Data, video: Bool) -> Int? {
        guard header.count == 5, let type = header.first else { return nil }
        let n = header.dropFirst().reduce(0) { $0 << 8 | Int($1) }
        switch (video, type, n) {
        case (true, 0x81, 7...65536), (true, 0x82, 10...16_777_216),
             (true, 0x85, 8), (true, 0x86, 0), (true,0x8c,2),
             (false, 2, 6), (false, 3, 7), (false, 4, 0), (false, 5, 8),
             (false, 6, 0), (false, lockNotice, 0), (false, resumeNotice, 16), (false, wiredProof, 48), (false, 7, 8), (false, 8, 5...4100),
             (false, 9, 4), (false, 10, 2), (false, 11, 10), (false, 12, 9), (false, 13, 9...4105), (false, 14, 4): return n
        default: return nil
        }
    }

    static func valid(_ type: UInt8, _ body: Data) -> Bool {
        switch type {
        case lockNotice: return body.isEmpty
        case wiredProof:
            guard body.count==48 else{return false}
            let a=body.dropFirst(16).prefix(16),b=body.suffix(16)
            return a != b && a.contains(where:{$0 != 0}) && b.contains(where:{$0 != 0})
        case resumeNotice: return body.count==16 && body.contains(where:{$0 != 0})
        case 2: return panel(body)
        case 3:
            guard body.count == 7 else { return false }
            let action = body[body.startIndex], count = body[body.startIndex+2]
            // Tablet strokes and explicit controls are finite, separate domains.
            let id=body[body.startIndex+1]
            if desktop(body) != nil {return true}
            if action==9 {return (count==3 && ((1...6).contains(id) || id==8)) || (count==4 && (1...7).contains(id))}
            if action==10 {return count==1 && (1...13).contains(id)}
            // Action 4 carries two-finger geometry. The second byte is a wrapping time sample.
            return (1...10).contains(count) && (action <= 3 || (action == 4 && count == 2))
        case 10: return body.count==2 && [0,24,50,60].contains(body[body.startIndex]) && body.last!<=2
        case 11:
            guard body.count == 10 else {return false}
            let d=Array(body)
            func field(_ i:Int)->Int {Int(d[i]) << 8 | Int(d[i+1])}
            return (1000...5000).contains(field(0)) && field(2) <= field(0)/4+8 &&
                field(4) <= 5000 && field(6) <= field(0) && field(8) <= field(2)
        case 0x8c: return body.count==2 && body.first!<=1 && [1,3,5,6,7].contains(body.last!)
        case 0x81: return body.count >= 7 && (body.first == 1 || body.first == 2) && panel(body.dropFirst().prefix(4), withDPI: false)
        case 0x82: return body.first == 0 || body.first == 1
        default: return true
        }
    }
}

// One bounded packet per direction. A slow send back-pressures its own reader,
// leaving the reverse direction free for touch, keyframe requests and pings.
final class LANBridge {
    private let queue: DispatchQueue
    private let pad, host: NWConnection
    private let highRefresh: Bool
    private let failure: (String) -> Void
    private let sent: (Int) -> Void
    private let rendered: () -> Void
    private var codecs:UInt8=0
    private var modernRate=0
    private var closed = false, configured = false
    private var submitted = false, delivered = false, acknowledged = false, started = false
    private let textInput:LANTextTarget?
    var onQuality:((WirelessQuality)->Void)?
    var onWiredReady:(()->Void)?
    var onWiredProof:((Data)->Void)?
    var onTabletLocked:((Data?)->Void)?
    var onDesktop:DesktopCommand?
    var onMirror:((Bool)->Void)?
    private var gestures=false,mirrored=false
    private var outstanding:UInt8=0
    private var lastDesktop:TimeInterval=0
    private var responseTimeout:DispatchWorkItem?
    private func announce(){
        if started,gestures,onDesktop != nil {sendControl(LANWire.desktopNotice(mirrored))}
    }
    private func finishDesktop(_ action:UInt8,_ result:UInt8){
        guard !closed,started,outstanding==action else{return}
        responseTimeout?.cancel();responseTimeout=nil
        outstanding=0
        sendControl(LANWire.desktopNotice(mirrored,result,action))
    }
    private func desktop(_ action:UInt8){
        guard started,!closed,gestures,let onDesktop else{return}
        let now=ProcessInfo.processInfo.systemUptime
        guard outstanding==0,now-lastDesktop>0.42 else{
            sendControl(LANWire.desktopNotice(mirrored,6,action));return
        }
        if mirrored && action != 16 {sendControl(LANWire.desktopNotice(true,4,action));return}
        var port:UInt16=0
        if case .hostPort(_,let source)?=host.currentPath?.localEndpoint {port=source.rawValue}
        lastDesktop=now;outstanding=action
        if action==16 {editor?.newTouch();finger=LANFingerTap()}
        let mirror=mirrored
        onDesktop(action,port,mirror){[weak self] result in
            self?.queue.async { [weak self] in
                guard let self,!closed,outstanding==action else{return}
                // A successful write to the private host pipe is not a mode
                // change. Wait for the renderer to verify and acknowledge it.
                guard action==16 && result==0 else{return finishDesktop(action,result)}
                let task=DispatchWorkItem{[weak self] in
                    guard let self,!closed,outstanding==16 else{return}
                    failure("屏幕模式切换超时，已停止本次连接")
                }
                responseTimeout=task
                queue.asyncAfter(deadline:.now()+9,execute:task)
            }
        }
    }
    private var reported:(UInt8,UInt8)?
    private var localBand:UInt8=0,lastTier:UInt8=0
    private var bandPending=false
    private var nextSample:TimeInterval=0
    private var finger=LANFingerTap()
    private var editor:PadTextSession?
    var audio:LANAudioChannel?
    private var credits=LANVideoCredits()
    private var audioPriority=false
    private var heldVideo:DispatchWorkItem?
    private var watchdog: DispatchSourceTimer?
    private var inputDeadline: DispatchTime = .distantFuture
    private var outputDeadline: DispatchTime = .distantFuture
    private var firstDeadline: DispatchTime = .distantFuture

    init(pad: NWConnection, port: UInt16, queue: DispatchQueue, highRefresh: Bool = false,
         textInput: LANTextTarget? = nil, sent: @escaping (Int) -> Void, rendered: @escaping () -> Void, failure: @escaping (String) -> Void) {
        self.highRefresh = highRefresh
        self.textInput = textInput
        self.pad = pad
        self.queue = queue
        self.failure = failure
        self.sent = sent
        self.rendered = rendered
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let options = NWParameters(tls: nil, tcp: tcp)
        options.requiredInterfaceType = .loopback
        options.preferNoProxies = true
        host = NWConnection(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!, using: options)
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now()+0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in
            guard let self, !closed else { return }
            let now = DispatchTime.now()
            if !started && now >= firstDeadline {
                failure("平板未确认显示首帧")
            } else if now >= inputDeadline || now >= outputDeadline {
                failure("无线画面连接超时")
            }
        }
        watchdog = timer
        timer.resume()
        inputDeadline = .now()+6
        firstDeadline = .now()+8
        // The tablet starts tearing down USB when it acknowledges the video command.
        let notBefore = DispatchTime.now()+0.25
        read(pad, count: 15) { [weak self] hello in
            guard let self, !closed else { return }
            guard LANWire.hello(hello, highRefresh:highRefresh) else { return failure("平板显示模式无效，请全屏打开 MorkSidePad") }
            codecs = hello.last! & 3
            modernRate = hello[hello.startIndex+6] == 2 ? Int(hello[hello.startIndex+13]):0
            queue.asyncAfter(deadline: notBefore) { [weak self] in self?.attach(hello) }
        }
    }

    func stop() {
        closed = true
        responseTimeout?.cancel();responseTimeout=nil
        editor?.stop();editor=nil
        audio?.close();audio=nil
        heldVideo?.cancel();heldVideo=nil
        watchdog?.cancel()
        watchdog = nil
        host.stateUpdateHandler = nil
        host.forceCancel()
    }

    private func attach(_ hello: Data) {
        guard !closed else { return }
        host.stateUpdateHandler = { [weak self] state in
            guard let self, !closed else { return }
            switch state {
            case .ready:
                host.send(content: hello, completion: .contentProcessed { [weak self] error in
                    guard let self, !closed else { return }
                    guard error == nil else { return failure("无法启动副屏画面") }
                    inputDeadline = .now()+6
                    outputDeadline = .now()+5
                    pump(video: false)
                    pump(video: true)
                })
            case .failed, .waiting, .cancelled: failure("副屏显示服务已断开")
            default: break
            }
        }
        host.start(queue: queue)
    }

    private func read(_ socket: NWConnection, count: Int, done: @escaping (Data) -> Void) {
        if count == 0 { done(Data()); return }
        socket.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            guard let self, !closed else { return }
            guard error == nil, let data, data.count == count else { return failure("无线画面连接已断开") }
            done(data)
        }
    }

    // The two directions can complete in either order once the first frame is
    // submitted. Neither queued writes nor periodic PONGs prove a visible frame.
    private func confirmDisplay() {
        guard !started, delivered, acknowledged else { return }
        started = true
        if let textInput {
            editor=PadTextSession(target:textInput,queue:queue){[weak self] in self?.sendControl($0)}
            sendControl(LANTextWire.capability)
        }
        if onQuality != nil {sendControl(WirelessQuality.capability)}
        if let audio {
            credits.begin(refresh:modernRate)
            sendControl(LANVideoCredits.capability)
            audio.attach(queue:queue){[weak self] data in
                guard let self else{return}
                if data.first==0x89 {audioPriority=true}
                sendControl(data)
                if data.first==0x8b {audioPriority=false;resumeVideo()}
            }
        }
        if modernRate>0,let onWiredReady,onWiredProof != nil {
            sendControl(LANWire.wiredCapability)
            onWiredReady()
        }
        rendered()
        if onTabletLocked != nil {
            sendControl(LANWire.wakeCapability)
            sendControl(LANWire.lockCapability)
        }
        announce()
    }

    // Sampling CoreWLAN can cross an XPC boundary. The video and touch
    // queues never wait for it, and no network names or addresses are read.
    private func updateQuality(_ band:UInt8,_ pressure:UInt8){
        reported=(band,pressure)
        let now=ProcessInfo.processInfo.systemUptime
        if !bandPending,now>=nextSample,let path=pad.currentPath {
            nextSample=now+12
            if path.usesInterfaceType(.wifi),
               let name=path.availableInterfaces.first(where:{$0.type == .wifi})?.name {
                bandPending=true
                DispatchQueue.global(qos:.utility).async{[weak self] in
                    let sample=WirelessQuality.localBand(name)
                    self?.queue.async{[weak self] in
                        guard let self,!closed else{return}
                        bandPending=false
                        localBand=sample
                        publishQuality()
                    }
                }
            }else{localBand=path.usesInterfaceType(.wiredEthernet) ? 1:0}
        }
        publishQuality()
    }
    private func publishQuality(){
        guard !closed,started,let (band,pressure)=reported else{return}
        let quality=WirelessQuality(mac:localBand,pad:band,pressure:pressure)
        onQuality?(quality)
        guard lastTier != quality.tier else{return}
        lastTier=quality.tier
        // Only a bounded, computed tier is sent on the local loopback link.
        host.send(content:Data([10,0,0,0,1,lastTier]),completion:.contentProcessed{[weak self] error in
            guard let self,!closed,error != nil else{return}
            failure("副屏显示服务已断开")
        })
    }

    // All writes share the same serial NWConnection queue. The complete
    // header+payload is submitted together, never inside a video packet.
    private func sendControl(_ data:Data){
        guard !closed,started else{return}
        pad.send(content:data,completion:.contentProcessed{[weak self] error in
            guard let self,!closed,error != nil else{return}
            failure("无线控制连接已断开")
        })
    }

    private func resumeVideo(){
        guard !closed,let heldVideo,!credits.full(priority:audioPriority,fast:highRefresh) else{return}
        heldVideo.cancel();self.heldVideo=nil
        pump(video:true)
    }
    private func pump(video: Bool) {
        guard !closed else{return}
        if video && credits.full(priority:audioPriority,fast:highRefresh) {
            // Back-pressure only the video reader. Control messages, audio
            // and touch continue to flow through the same authenticated link.
            guard heldVideo==nil else{return}
            let work=DispatchWorkItem{[weak self] in
                guard let self,!closed,heldVideo != nil else{return}
                credits.expire();resumeVideo()
            }
            heldVideo=work
            queue.asyncAfter(deadline:.now()+0.16,execute:work)
            return
        }
        let src = video ? host : pad, dst = video ? pad : host
        read(src, count: 5) { [weak self] header in
            guard let self, !closed else { return }
            guard let size = LANWire.size(header, video: video), let type = header.first,
                  type != 0x82 || configured else { return failure("副屏数据格式不匹配") }
            if type==LANWire.lockNotice {
                // Only this authenticated, rendered wireless stream may
                // end deliberately. Neither a bare EOF nor a timeout qualifies.
                guard started,let onTabletLocked else{return failure("锁屏通知顺序有误")}
                onTabletLocked(nil)
                return
            }
            if type == 6 {
                // Wireless-only first-render notification. The v1 host must never see this.
                guard submitted, !acknowledged else { return failure("首帧确认顺序有误") }
                acknowledged = true
                inputDeadline = .now()+6
                confirmDisplay()
                pump(video: false)
                return
            }
            read(src, count: size) { [weak self] body in
                guard let self, !closed else { return }
                guard LANWire.valid(type, body) else { return failure("副屏数据格式不匹配") }
                if type == 0x81 && codecs & body.first! == 0 {return failure("画面编码与平板协商结果不符")}
                if type == 11 && modernRate==0 {return failure("平板未协商帧率统计")}
                if type==LANWire.wiredProof {
                    // This packet must never enter the media relay or input parser.
                    if started,modernRate>0 {onWiredProof?(body)}
                    pump(video:false)
                    return
                }
                if type==LANWire.resumeNotice {
                    guard started,let onTabletLocked else{return failure("锁屏通知顺序有误")}
                    onTabletLocked(body)
                    return
                }
                if video && type==0x8c {
                    if started && outstanding==16 {
                        mirrored=body.first==1
                        onMirror?(mirrored)
                        finishDesktop(16,body.last!)
                    }
                    pump(video:true)
                    return
                }
                if !video && type==3,let command=LANWire.desktop(body) {
                    inputDeadline = .now()+6
                    desktop(command)
                    pump(video:false)
                    return
                }
                if !video && outstanding==16 && (type==3 || type==7 || type==8 || type==9 || type==13){
                    inputDeadline = .now()+6
                    pump(video:false)
                    return
                }
                if !video && type==14 {
                    if started,credits.receipt(LANTextWire.id(body)){resumeVideo()}
                    pump(video:false)
                    return
                }
                if !video && type==12 {
                    if started {audio?.receive(body)}
                    pump(video:false)
                    return
                }
                if type==10 {
                    guard started,onQuality != nil else{return failure("无线状态确认顺序有误")}
                    updateQuality(body[body.startIndex],body.last!)
                    pump(video:false)
                    return
                }
                if !video && ((7...9).contains(type) || type==13) {
                    if type != 7 {
                        editor?.handle(type,body)
                    } else if let press=finger.take(body,now:ProcessInfo.processInfo.systemUptime) {
                        editor?.handle(type,body,press:press)
                    }
                    pump(video:false)
                    return
                }
                if type==3 {
                    let now=ProcessInfo.processInfo.systemUptime
                    let action=body[body.startIndex]
                    credits.contact(action,at:now)
                    if action==2 || action==3 {resumeVideo()}
                    finger.touch(body,now:now)
                    if editor?.consumeContact(body)==true {
                        inputDeadline = .now()+6
                        pump(video:false)
                        return
                    }
                }
                let preferences=video && type==0x85 && body.prefix(4).elementsEqual([0x50,0x53,0x47,0x31])
                if preferences {gestures=body.dropFirst(4).prefix(2).contains(where:{$0 != 0})}
                if type == 0x81 { configured = true }
                if type == 0x82 { submitted = true;credits.frame() }
                dst.send(content: header + body, completion: .contentProcessed { [weak self] error in
                    guard let self, !closed else { return }
                    guard error == nil, type != 0x86 else { return failure("无线画面已结束") }
                    if video { outputDeadline = .now()+6 } else { inputDeadline = .now()+6 }
                    if preferences {announce()}
                    if type == 0x82 {
                        sent(size+5)
                        delivered = true
                        confirmDisplay()
                    }
                    pump(video: video)
                })
            }
        }
    }
}
