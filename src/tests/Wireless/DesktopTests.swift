
// A local renderer stand-in acknowledges mode changes without opening a display.
private final class DesktopFixture {
    private let lock=NSLock()
    private var source:UInt16=0
    private let submitted=DispatchSemaphore(value:0)
    let finished=DispatchSemaphore(value:0)

    func accepted(_ port:UInt16)->Bool {
        lock.lock();defer{lock.unlock()}
        return port>1024 && source==port
    }
    func submit(){submitted.signal()}
    func serve(_ listener:Int32){
        var address=sockaddr_in(),length=socklen_t(MemoryLayout<sockaddr_in>.size)
        let fd=withUnsafeMutablePointer(to:&address){
            $0.withMemoryRebound(to:sockaddr.self,capacity:1){accept(listener,$0,&length)}
        }
        precondition(fd>=0 && address.sin_addr.s_addr==UInt32(INADDR_LOOPBACK).bigEndian)
        lock.lock();source=UInt16(bigEndian:address.sin_port);lock.unlock()
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer{file.closeFile();finished.signal()}
        var timeout=timeval(tv_sec:5,tv_usec:0)
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
        func require(_ expected:Data){
            var bytes=[UInt8](repeating:0,count:expected.count)
            let n=recv(fd,&bytes,expected.count,MSG_WAITALL)
            precondition(n==expected.count && expected.elementsEqual(bytes),"unconsumed tablet command or missing ping")
        }
        require(ClientTests.hello)
        let preferences=Data([0x85,0,0,0,8,80,83,71,49,0,63,0,0])
        file.write(preferences)
        for step:UInt8 in 1...7{
            require(Data([5,0,0,0,8,0,0,0,0,0,0,0,step]))
            switch step {
            case 1:
                file.write(Data([0x81,0,0,0,7,2,11,64,7,8,0,1]))
                file.write(Data([0x82,0,0,0,10,1,0,0,0,0,0,0,0,0,0]))
            case 2...4:
                precondition(submitted.wait(timeout:.now()+2) == .success)
                // Fragment the private mode ACK across consecutive writes.
                file.write(Data([0x8c,0,0]))
                file.write(Data([0,2,step==4 ? 0:1,step==3 ? 7:1]))
            case 5:file.write(Data([0x85,0,0,0,8,80,83,71,49,0,0,0,0]))
            case 6:file.write(preferences)
            default:
                file.write(Data([0x8c,0,0,0,2,1,1]))
                file.write(Data([0x85,0,0,0,8,0,0,0,0,0,0,0,step]))
            }
        }
        var extra:UInt8=0
        let n=recv(fd,&extra,1,0)
        precondition(n==0 || (n<0 && errno==ECONNRESET))
    }
}

private extension ClientTests {
    static func desktop(_ client:LANClient,_ peer:LANPeer,_ listener:Int32,_ hostPort:UInt16){
        let fixture=DesktopFixture()
        DispatchQueue.global().async{fixture.serve(listener)}
        let actions:[UInt8]=[14,15,16,16,16,15]
        let modes=[false,false,false,true,true,false]
        let replies:[UInt8]=[1,8,0,0,0,2]
        var actionsSeen=0,streaming=false,ended=false
        client.start(peer:peer,hostPort:hostPort,desktop:{action,port,mirrored,reply in
            precondition(Thread.isMainThread && streaming && !ended && actionsSeen<actions.count)
            precondition(fixture.accepted(port) && port != hostPort)
            precondition(action==actions[actionsSeen] && mirrored==modes[actionsSeen] && client.mirrored==mirrored)
            let result=replies[actionsSeen]
            actionsSeen+=1
            reply(result)
            if action==16 {fixture.submit()}
        }){event in
            precondition(Thread.isMainThread)
            switch event {
            case .requestingVideo:precondition(!streaming && !client.mirrored)
            case .streaming:
                precondition(!streaming && client.frames==1 && client.bytes==15)
                streaming=true
            case .ended:ended=true
            default:preconditionFailure("unexpected event")
            }
        }
        let deadline=Date().addingTimeInterval(12)
        while !ended && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        precondition(ended && actionsSeen==actions.count && !client.mirrored)
        client.stop()
        precondition(fixture.finished.wait(timeout:.now()+1) == .success)
        print("PASS paired five-finger TLS, PSG1 + render before PS5G, both gestures and buttons, exact loopback peer port")
        print("PASS private 0x8c ACK, pending touch suppression, failed switch, mirror movement denial, move replies and disable/re-enable")
    }
}
