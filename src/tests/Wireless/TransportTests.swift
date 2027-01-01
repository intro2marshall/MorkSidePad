// This file is concatenated with Server.swift by check.sh. It uses the real
// reader, writer and loopback listener but never creates or captures a screen.
extension Server {
    fileprivate func openTestClient() throws ->(Int32,UInt16,UInt16) {
        var address=sockaddr_in()
        var length=socklen_t(MemoryLayout<sockaddr_in>.size)
        let fd=socket(AF_INET,SOCK_STREAM,0)
        precondition(fd>=0)
        var deadline=timeval(tv_sec:2,tv_usec:0)
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&deadline,socklen_t(MemoryLayout<timeval>.size))
        let rc=withUnsafeMutablePointer(to:&address){
            $0.withMemoryRebound(to:sockaddr.self,capacity:1){
                precondition(getsockname(listenFD,$0,&length)==0)
                return Darwin.connect(fd,$0,length)
            }
        }
        precondition(rc==0)
        let listenerPort=UInt16(bigEndian:address.sin_port)
        withUnsafeMutablePointer(to:&address){
            $0.withMemoryRebound(to:sockaddr.self,capacity:1){
                precondition(getsockname(fd,$0,&length)==0)
            }
        }
        return (fd,UInt16(bigEndian:address.sin_port),listenerPort)
    }
}
private final class Events:ServerDelegate{
    var current:UInt64=0
    let ready=DispatchSemaphore(value:0)
    let ended=DispatchSemaphore(value:0)
    func clientConnected(_ connection:UInt64){
        current=connection
        ready.signal()
    }
    func received(_ message:Incoming){preconditionFailure("No packets expected")}
    func clientDisconnected(){ended.signal()}
}
@main struct ServerTest{
    static func main()throws{
        let server=Server(port:0)
        let events=Events()
        server.delegate=events
        try server.start()
        var previous:UInt64=0
        for round in 1...100{
            let (fd,source,listener)=try server.openTestClient()
            precondition(events.ready.wait(timeout:.now()+2) == .success)
            let current=events.current
            precondition(current != previous)
            precondition(source>1024 && source != listener)
            precondition(server.matches(current,source:source))
            precondition(!server.matches(previous,source:source))
            precondition(!server.matches(current,source:listener))
            precondition(!server.matches(current,source:0) && !server.matches(current,source:1024))
            server.send(Data([99,98]),to:previous)
            precondition(!server.sendFrame(Data([97]),keyframe:true,to:previous))
            server.dropClient(previous)
            server.send(Data([1,2]),to:current)
            precondition(server.sendFrame(Data([3,UInt8(round)]),keyframe:true,to:current))
            var result=[UInt8](repeating:0,count:4)
            let count=recv(fd,&result,4,MSG_WAITALL)
            precondition(count==4 && result == [1,2,3,UInt8(round)])
            close(fd)
            precondition(events.ended.wait(timeout:.now()+2) == .success)
            let until=Date().addingTimeInterval(1)
            while server.hasClient && Date()<until{usleep(100)}
            precondition(!server.hasClient)
            precondition(!server.matches(current,source:source))
            previous=current
        }
        print("PASS 100 local transport handoffs, exact source port and session matching, stale HEVC frame, CONFIG and close cannot reach the next client")
    }
}
