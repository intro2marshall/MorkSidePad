
// Compiled as a test extension of the production client only in ClientCheck.sh.
private extension LANRun {
    var didTearDown: Bool {closed && pad == nil && event == nil}
    static func checkQueuedCancellation(_ peer:LANPeer, queue:DispatchQueue, finishPrompt:DispatchSemaphore) {
        var noPrompt=peer
        noPrompt.beforeSign={fatalError("cancelled connection reached signing")}
        let queued=LANRun(noPrompt,nil,queue)
        queue.sync {
            queued.sign(Data("PSW1".utf8)+Data(repeating:7,count:32))
            queued.close()
        }
        finishPrompt.signal()
        signerQueue.sync {}
        queue.sync {precondition(queued.didTearDown)}
        print("PASS cancelled queued connection never requests a signature")
    }
    func loopbackFixture() {
        let options = LANPolicy.tls(peer.fingerprint, queue)
        options.requiredInterfaceType = .loopback
        options.requiredLocalEndpoint = .hostPort(host:.ipv4(.loopback), port:.any)
        let c = NWConnection(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: peer.port)!, using: options)
        pad = c
        c.stateUpdateHandler = { [weak self] state in
            guard let self, !closed else { return }
            switch state {
            case .ready:
                guard let path = pad?.currentPath, path.status == .satisfied,
                      LANPolicy.matchesEndpoint(pad?.endpoint, ip:.loopback, port:peer.port) else { fatalError("path") }
                if let local = path.localEndpoint { precondition(LANPolicy.matchesEndpoint(local, ip:.loopback)) }
                if let remote = path.remoteEndpoint { precondition(LANPolicy.matchesEndpoint(remote, ip:.loopback, port:peer.port)) }
                authenticated = true
                handshake()
            case .failed, .waiting: fail("fixture")
            default: break
            }
        }
        c.start(queue: queue)
    }
}

private final class EditorTarget:LANTextTarget{
    var opens=0,commits=0
    func begin(x:UInt16,y:UInt16,reply:@escaping (Bool)->Void){
        precondition(x==0x0102 && y==0x0304)
        opens+=1
        reply(true)
    }
    func insert(_ text:String,reply:@escaping (Bool)->Void){
        precondition(text=="你好")
        commits+=1
        reply(true)
    }
    func dismiss(){}
}
private final class SplitKeyboardTarget:MacKeyboardTarget {
    let usesMacKeyboard=true
    var panels=0,presses=0
    func begin(x:UInt16,y:UInt16,reply:@escaping(Bool)->Void){fatalError("unexpected tablet IME")}
    func insert(_ value:String,reply:@escaping(Bool)->Void){fatalError("unexpected tablet text")}
    func dismiss(){}
    func beginKeyboard(x:UInt16,y:UInt16,finished:@escaping()->Void){
        precondition(x==0x0102 && y==0x0304)
        panels+=1
    }
    func coversKey(x:UInt16,y:UInt16)->Bool{y>32000}
    func pressKey(x:UInt16,y:UInt16){
        precondition(x==0x0102 && y==0x8804)
        presses+=1
    }
}
@main private enum ClientTests {
    static let hello = Data([1,0,0,0,10,0,1,11,64,7,8,1,53,60,2])
    static func policy() {
        let local: UInt32 = 0xc0a80101, mask: UInt32 = 0xffffff00
        for i in UInt32(0)...255 {
            precondition(LANPolicy.allowed(0xc0a80100+i, local: local, mask: mask) == (i>1 && i<255))
        }
        for other: UInt32 in [0x7f000001,0xa9fe0001,0xc0a80005,0x08080808,0xe00000fb,0xac200001,0xc0a80101] {
            precondition(!LANPolicy.allowed(other, local:local, mask:mask))
        }
        for bad: UInt32 in [0xff000000,0xffff00f0,0xfffffffe,0xffffffff,0] {
            precondition(!LANPolicy.allowed(local+1, local:local, mask:bad))
        }
        precondition(LANPolicy.allowed(0x0a000102,local:0x0a000001,mask:0xffff0000))
        precondition(LANPolicy.allowed(0xac1ffe02,local:0xac1ffe04,mask:mask))
        precondition(LANPolicy.localName("test.local.") && !LANPolicy.localName("test.local.example."))
        let mapped = NWEndpoint.hostPort(host:.ipv6(IPv6Address("::ffff:127.0.0.1")!),port:1234)
        precondition(LANPolicy.matchesEndpoint(mapped, ip:.loopback,port:1234))
        precondition(!LANPolicy.matchesEndpoint(mapped, ip:.loopback,port:1235))
        precondition(!LANPolicy.matchesEndpoint(.hostPort(host:.ipv6(.loopback),port:1234),ip:.loopback))
        precondition(LANWire.size(Data([6,0,0,0,0]),video:false)==0)
        precondition(LANWire.size(Data([6,0,0,0,1]),video:false)==nil)
        precondition(LANWire.size(Data([6,0,0,0,0]),video:true)==nil)
        precondition(LANWire.hello(hello))
        for (kind,lo,hi) in [(UInt8(12),9,9),(13,9,4105)] {
            for n in [0,lo-1,lo,hi,hi+1] {
                let header=Data([kind,0,0,UInt8(n>>8),UInt8(n&255)])
                precondition(LANWire.size(header,video:false)==((lo...hi).contains(n) ? n:nil))
                precondition(LANWire.size(header,video:true)==nil)
            }
        }
        precondition(LANWire.size(Data([10,0,0,0,2]),video:false)==2)
        precondition(LANWire.size(Data([10,0,0,0,1]),video:false)==nil)
        precondition(LANWire.size(Data([10,0,0,0,2]),video:true)==nil)
        precondition(!LANWire.valid(10,Data([24,3])) && !LANWire.valid(10,Data([51,0])))
        precondition(!LANWire.valid(10,Data([24])) && LANWire.valid(10,Data([0,0])))
        for mac:UInt8 in [0,1,24,50,60] {
            for pad:UInt8 in [0,24,50,60] {
                let q=WirelessQuality(mac:mac,pad:pad,pressure:0)
                precondition((q.tier==1)==(mac==24 || pad==24))
                precondition((mac==24 || pad==24)==q.label.contains("2.4 GHz"))
                precondition(WirelessQuality(mac:mac,pad:pad,pressure:1).tier==2)
                precondition(WirelessQuality(mac:mac,pad:pad,pressure:2).tier==3)
            }
        }
        var fast=hello;fast[13]=144;fast[14]=0x82
        precondition(LANWire.hello(fast,highRefresh:true) && !LANWire.hello(fast) && !LANWire.hello(hello,highRefresh:true))
        for i in 0..<15 {
            var altered = hello; altered[i] ^= 1
            precondition(!LANWire.hello(altered))
            precondition(!LANWire.hello(hello.prefix(i)))
        }
        precondition(LANWire.size(Data([1,0,0,0,10]), video:false)==nil)
        precondition(LANWire.size(Data([0x82,255,255,255,255]), video:true)==nil)
        precondition(LANWire.size(Data([0x82,1,0,0,1]), video:true)==nil)
        precondition(LANWire.size(Data([3,0,0,0,7]), video:false)==7)
        precondition(!LANWire.valid(3,Data([4,3,1,0,0,0,0])))
        for code:UInt8 in 0...255 {
            for count:UInt8 in 0...10 {
                let shape=(count==3 && ((1...6).contains(code) || code==8)) || (count==4 && (1...7).contains(code)) || (count==5 && [1,3,4].contains(code))
                let shortcut=count==1 && (1...16).contains(code)
                precondition(LANWire.valid(3,Data([9,code,count,0,0,0,0]))==shape)
                precondition(LANWire.valid(3,Data([10,code,count,0,0,0,0]))==shortcut)
            }
        }
        precondition(LANWire.size(Data([0x85,0,0,0,8]),video:true)==8)
        for (shape,action) in [(UInt8(3),UInt8(14)),(4,15),(1,16)]{
            precondition(LANWire.desktop(Data([9,shape,5,1,2,3,4]))==action)
            precondition(LANWire.desktop(Data([10,action,1,1,2,3,4]))==action)
        }
        precondition(LANWire.desktopNotice(true,1,16)==Data([133,0,0,0,8,80,83,53,71,1,1,1,16]))
        precondition(LANWire.size(Data([140,0,0,0,2]),video:false)==nil)
        precondition(!LANWire.valid(140,Data([2,1])) && !LANWire.valid(140,Data([0,0])))
        print("PASS 5632 wireless gesture and button envelopes, fixed five-finger directions and host-only mode reply")
        precondition(LANPolicy.signature(Data(repeating:0,count:36)) { _ in fatalError() } == nil)
    }

    static func listener() -> (Int32, UInt16) {
        let fd = socket(AF_INET,SOCK_STREAM,0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        addr.sin_len = UInt8(size)
        withUnsafeMutablePointer(to:&addr) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
                precondition(bind(fd,$0,size)==0 && listen(fd,1)==0)
                precondition(getsockname(fd,$0,&size)==0)
            }
        }
        return (fd, UInt16(bigEndian:addr.sin_port))
    }

    static func host(_ listener: Int32, _ i: Int) {
        let fd = accept(listener,nil,nil)
        precondition(fd>=0)
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { file.closeFile() }
        precondition(LANWire.hello(file.readData(ofLength:15),highRefresh:i==6))
        if i != 3 {
            precondition(file.readData(ofLength:12) == Data([3,0,0,0,7,4,91,2,1,2,3,4]))
            file.write(Data([0x81,0,0,0,7,2,11,64,7,8,0,1]))
            file.write(Data([0x82,0,4,0,0,1]))
            file.write(Data(repeating:99,count:262143))
        }
        if i==8{
            for tier:UInt8 in [1,2,3,0] {
                precondition(file.readData(ofLength:6)==Data([10,0,0,0,1,tier]))
            }
        }
        if i==8 || i==9 {
            precondition(file.readData(ofLength:12)==Data([3,0,0,0,7,0,30,1,1,2,3,4]))
            precondition(file.readData(ofLength:12)==Data([3,0,0,0,7,2,36,1,1,2,3,4]))
        }
        var pings = 0
        while true {
            var input = [UInt8](repeating:0,count:13)
            let n = Darwin.recv(fd, &input, 13, MSG_WAITALL)
            if n == 0 || (n < 0 && errno == ECONNRESET) { break }
            // A leaked five-byte ACK reaches this assertion instead of the expected PING.
            precondition(n == 13 && input == [5,0,0,0,8,0,1,2,3,4,5,6,7])
            pings += 1
            file.write(Data([0x85,0,0,0,8,0,1,2,3,4,5,6,7]))
        }
        precondition(i==5 ? pings>=10 : pings==((i==2 || i>=6) ? 1:0))
    }

    static func main() throws {
        policy()
        let client = LANClient()
        let invalid = LANPeer(port:0, fingerprint:Data())
        var callbacks = 0
        for _ in 0..<12 {
            client.start(peer:invalid,hostPort:nil) { _ in fatalError("late callback") }
            client.stop()
        }
        client.start(peer:invalid,hostPort:nil) { e in
            guard case .ended = e, Thread.isMainThread else { fatalError("wrong callback") }
            callbacks += 1
        }
        RunLoop.current.run(until:Date(timeIntervalSinceNow:0.15))
        precondition(callbacks == 1 && client.bytes == 0 && client.frames == 0)
        client.stop()
        print("PASS subnet, HELLO, limits, stop suppression and main-thread callback")
        let (fd, hostPort) = listener()
        defer { close(fd) }
        let mock = Process()
        mock.executableURL = URL(fileURLWithPath:CommandLine.arguments[1])
        mock.arguments = Array(CommandLine.arguments.dropFirst(2))
        if CommandLine.arguments.last != "--desktop" {
            mock.arguments?.append(contentsOf:LockCase.allCases.map(\.rawValue))
        }
        let inPipe=Pipe(), outPipe=Pipe()
        mock.standardInput=inPipe; mock.standardOutput=outPipe
        try mock.run()
        defer { if mock.isRunning { mock.terminate() } }
        let signer = LANPeer(port:1,fingerprint:Data())
        inPipe.fileHandleForWriting.write(signer.fixture.publicKey.x963Representation)
        let info=outPipe.fileHandleForReading.readData(ofLength:34)
        precondition(info.count==34)
        let port = UInt16(info[0])<<8 | UInt16(info[1])
        let desktopPeer=LANPeer(port:port,fingerprint:Data(info.suffix(32)),fixture:signer.fixture)
        if CommandLine.arguments.last=="--desktop" || CommandLine.arguments.last=="--lock" {
            if CommandLine.arguments.last=="--lock" {lockCases(client,desktopPeer,fd,hostPort)}
            else {desktop(client,desktopPeer,fd,hostPort)}
            mock.waitUntilExit()
            precondition(mock.terminationStatus==0)
            return
        }
        let q=DispatchQueue(label:"client.test")
        for i in 0..<10 {
            var pin = Data(info.suffix(32))
            if i==0 { pin[0] ^= 1 }
            let peer=LANPeer(port:port,fingerprint:pin,fixture:signer.fixture,delay:i==1 ? 5.4:0)
            let run=LANRun(peer,i>=2 ? hostPort:nil,q,i==6)
            let target=EditorTarget()
            let hosted=SplitKeyboardTarget()
            let audio=LANAudioChannel(),audioDone=DispatchSemaphore(value:0)
            if i==9{run.textInput=hosted;run.audio=audio}
            var feedback=[UInt8]()
            if i==8{run.textInput=target;run.onQuality={feedback.append($0.tier)}}
            let done=DispatchSemaphore(value:0)
            var delivered=0, events=[String]()
            run.count={n in delivered += n}
            run.event={ event, afterEvent in
                switch event {
                case .verified: events.append("verified"); done.signal()
                case .requestingVideo: events.append("video"); afterEvent?()
                case .streaming:
                    precondition(delivered>0); events.append("streaming")
                    if i==9 {
                        DispatchQueue.global().async{
                            let until=ProcessInfo.processInfo.systemUptime+2.0
                            while !audio.supported && ProcessInfo.processInfo.systemUptime<until {usleep(1000)}
                            precondition(audio.open(42,valid:{true}))
                            for seq in 1...25 {
                                precondition(audio.write(Data(repeating:seq==1 ? 0:UInt8(seq),count:1920),ticket:42,valid:{true}))
                                usleep(6000)
                            }
                            audio.stop(42,wait:true);audioDone.signal()
                        }
                    }
                case .tabletLocked,.lockedForResume:preconditionFailure("ordinary disconnect treated as lock")
                case .ended(let why,let recoverable):
                    switch why {
                    case "无线画面连接超时": precondition(recoverable);events.append("silent")
                    case "fixture": events.append("rejected")
                    case "首帧确认顺序有误": events.append("order")
                    case "平板未确认显示首帧": events.append("timeout")
                    default: events.append("ended")
                    }
                    done.signal()
                }
            }
            let finished = DispatchSemaphore(value:0)
            if i>=2 { DispatchQueue.global().async { host(fd,i);finished.signal() } }
            let began = ProcessInfo.processInfo.systemUptime
            q.async { run.loopbackFixture() }
            if i==1 {
                Thread.sleep(forTimeInterval:0.4)
                let free=DispatchSemaphore(value:0)
                q.async {free.signal()}
                precondition(free.wait(timeout:.now()+0.3) == .success)
            }
            precondition(done.wait(timeout:.now()+((i==5 || i==1 || i>=7) ? 12:5)) == .success)
            q.sync { run.close() }
            if i>=2 { precondition(finished.wait(timeout:.now()+1) == .success) }
            if i==5 { precondition(ProcessInfo.processInfo.systemUptime-began >= 8) }
            if i==7 { precondition(ProcessInfo.processInfo.systemUptime-began >= 6) }
            if i==8 {
                precondition(target.opens==1 && target.commits==1 && feedback==[1,1,2,3,0])
                print("PASS negotiated feedback, deduplication, band 2.4 GHz, congestion, 5 GHz recovery")
            }
            if i==9 {
                precondition(audioDone.wait(timeout:.now()+0.5) == .success && !audio.supported)
                print("PASS 25 PCM blocks over the paired TLS channel with ACK and stop, no audio forwarded to HEVC host")
                precondition(hosted.panels==1 && hosted.presses==5)
                print("PASS hosted keyboard across paired TLS, five stationary taps, no Android IME, no leaked desktop clicks")
            }
            if i==1 { precondition(ProcessInfo.processInfo.systemUptime-began >= 5.4) }
            let expected = [["rejected"],["verified"],["video","streaming","ended"],["video","order"],
                            ["video","ended"],["video","timeout"],["video","streaming","order"],
                            ["video","streaming","silent"],["video","streaming","ended"],["video","streaming","ended"]]
            precondition(events == expected[i], "\(i): \(events)")
            precondition(delivered == (i>=2 && i != 3 ? 262149:0))
        }
        let waiting=DispatchSemaphore(value:0), finishPrompt=DispatchSemaphore(value:0), returned=DispatchSemaphore(value:0)
        let delayed = LANPeer(port:port, fingerprint:Data(info.suffix(32)), fixture:signer.fixture, beforeSign:{
            waiting.signal()
            precondition(finishPrompt.wait(timeout:.now()+3) == .success)
            returned.signal()
        })
        let cancelled=LANRun(delayed,hostPort,q)
        cancelled.event={_,_ in fatalError("cancelled run delivered an event")}
        q.async { cancelled.loopbackFixture() }
        precondition(waiting.wait(timeout:.now()+3) == .success)
        q.sync { cancelled.close() }
        // The first fake authorization is still pending. Queue and cancel a
        // replacement, then verify it never asks the test identity to sign.
        LANRun.checkQueuedCancellation(delayed,queue:q,finishPrompt:finishPrompt)
        precondition(returned.wait(timeout:.now()+1) == .success)
        desktop(client,desktopPeer,fd,hostPort)
        lockCases(client,desktopPeer,fd,hostPort)
        mock.waitUntilExit()
        precondition(mock.terminationStatus==0)
        q.sync { precondition(cancelled.didTearDown) }
        print("PASS cancelling during pending authorization closes the connection and suppresses late video requests")
        print("PASS delayed keychain fixture (5.4 seconds), responsive network queue, signed handoff")
        print("PASS render ACK consumed, early/duplicate ACK rejected, pre-ACK disconnect, eight-second ACK timeout despite pings")
        print("PASS recoverable silent link after render, 3.7 s packet gap tolerated, one Chinese insert over paired protocol and no text sent to video host")
        print("PASS Java TLS 1.3, mismatched pin, challenge, preflight, fragmented HELLO, HEVC relay, touch, ping, shutdown")
    }
}
