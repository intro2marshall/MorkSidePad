import Foundation
import Darwin

// A private socket pair carries status only. It accepts no external connections,
// raw input, coordinates, file paths or display settings.
enum ProofSignal:UInt8 {
    case waiting=0, first=1, second=2, spread=3, passed=4, active=5
    case unavailable=6, obscured=7, failed=8
    var step:Int?{(1...4).contains(rawValue) ? Int(rawValue)-1:nil}
}
enum ProofCommand:UInt8 {case wait=0, accept=1, hide=2, stop=3}
enum ProofWire {
    static func prepare(_ fd:Int32)->Bool {
        var on:Int32=1
        return setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&on,socklen_t(MemoryLayout<Int32>.size))==0
    }
    static func write(_ fd:Int32,_ value:UInt8)->Bool {
        var value=value
        return Darwin.send(fd,&value,1,MSG_DONTWAIT)==1
    }
    // nil is EOF or failure. Bytes are kept in order for strict validation.
    static func take(_ fd:Int32)->[UInt8]? {
        var bytes=[UInt8](repeating:0,count:32)
        let len=Darwin.recv(fd,&bytes,bytes.count,MSG_DONTWAIT)
        if len<0 && (errno==EAGAIN || errno==EWOULDBLOCK || errno==EINTR){return []}
        return len>0 ? Array(bytes.prefix(len)):nil
    }
}
