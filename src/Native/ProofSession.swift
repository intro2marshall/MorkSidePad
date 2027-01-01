import Foundation
import Darwin

// Start AppKit only after the tablet's matching service is linked. On macOS
// 27.3 we have seen an NSScreen created before link retain a zero capability
// while a new client already sees MultiTouch on that very same display.
final class ProofSession {
    private var channel:Int32 = -1
    private var task:Process?
    private var last=ProcessInfo.processInfo.systemUptime
    private var reply=ProofSignal.waiting
    private var activated=false
    init?(target:PadTarget, executable:URL,monitorOnly:Bool=false) {
        var fds=[Int32](repeating:-1,count:2)
        guard socketpair(AF_UNIX,SOCK_STREAM,0,&fds)==0 else{return nil}
        let input=FileHandle(fileDescriptor:fds[1],closeOnDealloc:true)
        defer{try? input.close()}
        channel=fds[0]
        guard ProofWire.prepare(channel),fcntl(channel,F_SETFD,FD_CLOEXEC)==0 else{close();return nil}
        let process=Process()
        process.executableURL=executable
        process.arguments=[String(target.id),target.uuid,String(Int(target.bounds.width)),String(Int(target.bounds.height))]
        if monitorOnly{process.arguments?.append("--monitor-bound-display")}
        process.standardInput=input
        process.standardOutput=FileHandle.nullDevice
        process.standardError=FileHandle.nullDevice
        do{try process.run()}catch{close();return nil}
        task=process
    }
    deinit{close()}
    func close() {
        if channel>=0 {
            _=ProofWire.write(channel,ProofCommand.stop.rawValue)
            Darwin.close(channel);channel = -1
        }
        if let process=task {
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+0.55){
                if process.isRunning {process.terminate()}
            }
            task=nil
        }
    }
    func poll(_ command:ProofCommand)->ProofSignal {
        guard channel>=0,let bytes=ProofWire.take(channel) else{return .failed}
        let now=ProcessInfo.processInfo.systemUptime
        for b in bytes {
            guard let item=ProofSignal(rawValue:b) else{return .failed}
            switch item {
            case .failed,.obscured,.unavailable:return item
            case .active:guard activated else{return .failed}
            case .waiting:guard reply == .waiting else{return .failed}
            default:
                if let step=item.step {
                    if let was=reply.step {
                        guard step==was || step==was+1 else{return .failed}
                    }else if reply != .waiting || step != 0{return .failed}
                }
            }
            reply=item;last=now
        }
        guard now-last<(reply == .waiting ? 2.6:0.8),
              ProofWire.write(channel,command.rawValue) else{return .failed}
        if command == .hide{activated=true}
        return reply
    }
}
