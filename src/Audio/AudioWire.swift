import Foundation
import Darwin

// Fixed-rate 10 ms PCM16LE stereo blocks. One outstanding block at most.
// A stalled receiver must never leave the Mac muted.
final class AudioWire:USBListener {
    static let bytes=480*2*2
    private var active=false
    private func deadlines(_ ms:Int) -> Bool {
        var timeout=timeval(tv_sec:ms/1000,tv_usec:Int32(ms%1000)*1000)
        let size=socklen_t(MemoryLayout<timeval>.size)
        var yes:Int32=1
        return setsockopt(peer,IPPROTO_TCP,TCP_NODELAY,&yes,4)==0 &&
            setsockopt(peer,SOL_SOCKET,SO_SNDTIMEO,&timeout,size)==0 &&
            setsockopt(peer,SOL_SOCKET,SO_RCVTIMEO,&timeout,size)==0
    }
    func connect(_ session:String, whileValid:()->Bool) -> Bool {
        guard session.utf8.count==32,session.utf8.allSatisfy({(48...57).contains($0) || (97...102).contains($0)}),
              acceptGreeting(Array(("PA01"+session).utf8),timeout:2.3,keepGoing:whileValid),
              whileValid(),deadlines(1200) else{return false}
        var begin:UInt8=0x41, ready:UInt8=0
        guard Darwin.send(peer,&begin,1,0)==1,Darwin.recv(peer,&ready,1,0)==1,ready==0x52,
              whileValid(),deadlines(180) else{return false}
        active=true
        return true
    }
    func write(_ frame:Data)->Bool {
        guard active,frame.count==Self.bytes else{return false}
        let sent=frame.withUnsafeBytes{raw -> Bool in
            guard let base=raw.baseAddress else{return false}
            var offset=0
            while offset<raw.count {
                let n=Darwin.send(peer,base.advanced(by:offset),raw.count-offset,0)
                if n<0 && errno==EINTR {continue}
                guard n>0 else{return false}
                offset+=n
            }
            return true
        }
        var ack:UInt8=0
        active=sent && Darwin.recv(peer,&ack,1,0)==1 && ack==0x4b
        return active
    }
    // Half-close, then wait briefly for Android to pause and flush before
    // releasing local muting. Never wait on the UI or the real-time thread.
    @discardableResult func finishPlayback()->Bool{
        guard peer>=0 else{return false}
        active=false
        Darwin.shutdown(peer,SHUT_WR)
        let until=ProcessInfo.processInfo.systemUptime+0.12
        var byte:UInt8=0
        while true {
            let left=Int32((until-ProcessInfo.processInfo.systemUptime)*1000)
            guard left>0 else{return false}
            var slot=pollfd(fd:peer,events:Int16(POLLIN),revents:0)
            let ready=poll(&slot,1,left)
            if ready<0 && errno==EINTR {continue}
            guard ready>0 else{return false}
            let n=Darwin.recv(peer,&byte,1,MSG_DONTWAIT)
            if n==0{return true}
            if n<0 && errno != EINTR && errno != EAGAIN{return false}
        }
    }
    func finish() {
        active=false
        if peer>=0 {Darwin.shutdown(peer,SHUT_RDWR)}
    }
}
