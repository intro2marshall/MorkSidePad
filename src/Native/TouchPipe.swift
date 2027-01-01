import Foundation
import Darwin

// A separate, temporary USB control channel. No contact coordinates are
// accepted here. PS23 can send the display geometry and local preferences.
// A previously verified pair can request its bonded computer once, by
// public address digest. Subsequent control messages cannot change peers.
enum ContactStage:UInt8 { case waiting=0, test=1, live=2, stop=3, hold=4 }
struct PadReply {
    let stage:ContactStage
    let state:UInt8
    init?(_ value:UInt8) {
        guard let mode=ContactStage(rawValue:value>>4), mode != .stop, value&15<=10 else{return nil}
        stage=mode;state=value&15
    }
    var error:String? {
        switch state {
        case 0...3:return nil
        case 4:return "未允许「附近的设备」。仍可使用 USB 兼容触控。"
        case 5:return "请先打开平板的蓝牙。"
        case 6:return "在 Mac 前台打开「系统设置 → 蓝牙」，从平板蓝牙设置配对，再回到副屏测试。"
        case 7:return "系统无法启用蓝牙触摸设备。请检查是否有其他应用正在使用该功能。"
        case 8:return "蓝牙连接已断开，已返回 USB 兼容触控。"
        case 9:return "测试已取消。"
        default:return "画面或前台应用已改变，测试已停止。"
        }
    }
}

// Each USB channel gets a private one-use loopback listener. Never bind a LAN interface.
class USBListener {
    private let server:Int32
    let port:UInt16
    private(set) var peer:Int32 = -1
    init?(){
        let fd=Darwin.socket(AF_INET,SOCK_STREAM,0)
        guard fd>=0 else{return nil}
        var addr=sockaddr_in()
        addr.sin_len=UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family=sa_family_t(AF_INET)
        addr.sin_addr.s_addr=inet_addr("127.0.0.1")
        var size=socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok=withUnsafeMutablePointer(to:&addr){ ptr in
            ptr.withMemoryRebound(to:sockaddr.self,capacity:1){ p in
                Darwin.bind(fd,p,size)==0 && Darwin.listen(fd,1)==0 &&
                getsockname(fd,p,&size)==0
            }
        }
        guard ok else{Darwin.close(fd);return nil}
        server=fd
        port=UInt16(bigEndian:addr.sin_port)
    }
    deinit{if peer>=0{Darwin.close(peer)};Darwin.close(server)}
    func acceptGreeting(_ expected:[UInt8],timeout:Double,keepGoing:()->Bool)->Bool {
        guard !expected.isEmpty,peer<0 else{return false}
        let deadline=ProcessInfo.processInfo.systemUptime+timeout
        while ProcessInfo.processInfo.systemUptime<deadline && keepGoing(){
            var slot=pollfd(fd:server,events:Int16(POLLIN),revents:0)
            let count=poll(&slot,1,120)
            if count<0{return false}
            if count==0{continue}
            let fd=Darwin.accept(server,nil,nil)
            guard fd>=0 else{return false}
            var enabled:Int32=1, timeout=timeval(tv_sec:1,tv_usec:200000)
            guard setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&enabled,4)==0,
                  setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))==0,
                  setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))==0
            else{Darwin.close(fd);return false}
            var buf=[UInt8](repeating:0,count:expected.count)
            guard recv(fd,&buf,expected.count,MSG_WAITALL)==expected.count,buf==expected else{
                Darwin.close(fd);continue
            }
            peer=fd
            return true
        }
        return false
    }
}

final class TouchPipe:USBListener {
    private var extended=false
    private var previousLayout=[UInt8]()
    func accept(_ ticket:String,version:Int=22,keepGoing:()->Bool)->Bool{
        guard version==22 || version==23 else{return false}
        let expected=Array(("PS"+String(version)+ticket).utf8)
        guard acceptGreeting(expected,timeout:6,keepGoing:keepGoing) else{return false}
        extended=version==23
        return true
    }
    func send(_ stage:ContactStage)->Bool{
        var word=stage.rawValue
        return peer>=0 && Darwin.send(peer,&word,1,0)==1
    }
    func exchange(_ stage:ContactStage,layout:[UInt8]=[],restore:[UInt8]=[])->PadReply?{
        var ack:UInt8=0
        guard restore.isEmpty || (extended && restore.count==32) else{return nil}
        if extended && stage != .stop {
            guard layout.count==6 else{return nil}
            if layout != previousLayout {
                let begin=previousLayout.isEmpty && !restore.isEmpty
                guard !begin || stage == .waiting else{return nil}
                let message=[stage.rawValue | (begin ? 0xc0:0x80)]+layout+(begin ? restore:[])
                guard peer>=0,Darwin.send(peer,message,message.count,0)==message.count else{return nil}
                previousLayout=layout
            }else if !send(stage){return nil}
        }else if !send(stage){return nil}
        guard Darwin.recv(peer,&ack,1,0)==1 else{return nil}
        return PadReply(ack)
    }
}
