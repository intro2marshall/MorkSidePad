import Foundation
import Combine
import Darwin

// One owner per active, verified USB stream. The shell on the Pad owns
// restoration, including when the Mac process disappears along with its pipe.
final class GestureLease:ObservableObject {
    static let preference="tablet.liuqin.pauseSystemGestures"
    @Published var enabled=UserDefaults.standard.bool(forKey:preference) {
        didSet {
            UserDefaults.standard.set(enabled,forKey:Self.preference)
            blocked=nil
            sync(viewer:requested,transportID:requestedID)
        }
    }
    enum State:String {
        case inactive="未调整系统手势", pending="正在核对 USB 画面", active="已暂停系统截屏、分屏和导航手势"
        case adjusting="正在切换导航并等待副屏画面"
        case idle="等待副屏回到前台", restoring="正在恢复小米手势"
        case failed="系统设置未生效", changed="检测到手动修改，已暂停调整"
        case unsupported="当前系统不支持自动调整", recovery="请接回 USB 核对恢复状态"
    }
    var prepareForChange:(()->Void)?
    var onSettled:(()->Void)?
    private var started=0.0
    var changing:Bool {
        switch state{
        case .pending,.idle:return child != nil && ProcessInfo.processInfo.systemUptime-started<7
        case .restoring,.adjusting:return true
        default:return false
        }
    }
    @Published private(set) var state:State = .inactive {
        didSet{
            guard state != oldValue else{return}
            if state == .adjusting || state == .restoring {prepareForChange?()}
            else if state == .active || state == .inactive || state == .failed || state == .changed || state == .unsupported {
                onSettled?()
            }
        }
    }
    private var requested:UInt16?,running:UInt16?,blocked:UInt16?
    private var requestedID:UInt64?,runningID:UInt64?
    private var child:Process?,input:FileHandle?,timer:Timer?
    private var restoringForWiFi:((Bool)->Void)?
    private var terminalRestore=false
    private var recoveryID:UInt64?
    var hasSession:Bool {child != nil}
    func needsRecovery(_ id:UInt64)->Bool {state == .recovery && recoveryID==id}

    /// Stop the existing heartbeat. Its shell owns both Android settings and
    /// must explicitly confirm restoration before the USB viewer can switch.
    func releaseForWiFi(viewer:UInt16,transportID:UInt64,completed:@escaping(Bool)->Void) {
        guard child != nil,running==viewer,runningID==transportID else{completed(false);return}
        // A cancelled handoff may be followed by another click while the
        // same child is still restoring. Only the latest request can proceed.
        let previous=restoringForWiFi
        restoringForWiFi=completed
        sync(viewer:nil)
        previous?(false)
    }
    private var buffer=Data(),retry=0.0
    private var target:UInt16?{enabled ? requested:nil}

    func sync(viewer:UInt16?,transportID:UInt64?=nil) {
        let id=viewer==nil ? nil:transportID
        if viewer != requested || id != requestedID {blocked=nil;retry=0}
        requested=viewer;requestedID=id
        if child != nil {
            if target != running || id != runningID {finish()}
            return
        }
        guard let port=target,let id else{
            if state != .recovery {state = .inactive}
            return
        }
        guard port != blocked,ProcessInfo.processInfo.systemUptime >= retry else{return}
        guard let url=Bundle.main.url(forResource:"gesture-lease",withExtension:"sh"),
              let script=try? String(contentsOf:url,encoding:.utf8) else{
            blocked=port;state = .failed;return
        }
        let p=Process(),send=Pipe(),receive=Pipe()
        p.executableURL=adb
        let quoted=script.replacingOccurrences(of:"'",with:"'\\''")
        p.arguments=["-t",String(id),"shell","-T","sh -c '\(quoted)' guard \(port)"]
        p.standardInput=send;p.standardOutput=receive;p.standardError=FileHandle.nullDevice
        let reader=receive.fileHandleForReading,writer=send.fileHandleForWriting
        _=fcntl(writer.fileDescriptor,F_SETNOSIGPIPE,1)
        started=ProcessInfo.processInfo.systemUptime
        child=p;input=writer;running=port;runningID=id;state = .pending
        terminalRestore=false
        buffer.removeAll(keepingCapacity:true)
        do {try p.run()}catch{
            closeInput();child=nil;running=nil;runningID=nil
            state = .failed;blocked=port
            return
        }
        // Drain the pipe in order before reporting termination. With separate
        // termination/readability callbacks, a fast exit can drop "restored".
        DispatchQueue.global(qos:.utility).async { [weak self] in
            var drained=false,bytes=[UInt8](repeating:0,count:1024)
            while true {
                // FileHandle.read(upToCount:) can wait for a full buffer. The
                // receiver needs its first heartbeat immediately after "idle".
                let count=Darwin.read(reader.fileDescriptor,&bytes,1024)
                if count<0 && errno==EINTR {continue}
                if count<=0 {drained=count==0;break}
                let chunk=Data(bytes.prefix(count))
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.child===p else{return}
                    self.read(chunk)
                }
            }
            if !drained {
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.child===p else{return}
                    self.finish()
                }
            }
            p.waitUntilExit()
            DispatchQueue.main.async { [weak self,drained] in
                guard let self,self.child===p else{return}
                self.ended(p.terminationStatus,port,id,drained)
            }
        }
    }
    private func ended(_ code:Int32,_ port:UInt16,_ id:UInt64,_ drained:Bool){
        let release=restoringForWiFi
        restoringForWiFi=nil
        let restored=drained && code==0 && terminalRestore && buffer.isEmpty
        closeInput()
        child=nil;running=nil;runningID=nil
        if code==5 || (release != nil && !restored) {
            recoveryID=id
            state = .recovery
            retry=ProcessInfo.processInfo.systemUptime+8
        }else if target != port || requestedID != id {
            state = .inactive
            sync(viewer:requested,transportID:requestedID)
        }else{
            if code==2 || code==3 || code==6 || code==7 {
                state=code==2 ? .unsupported:code==7 ? .changed:.failed
                blocked=port
            }else{state = .pending}
            retry=ProcessInfo.processInfo.systemUptime+1
        }
        release?(restored)
    }
    private func read(_ chunk:Data) {
        buffer.append(chunk)
        while let nl=buffer.firstIndex(of:10){
            let line=String(decoding:buffer.prefix(upTo:nl),as:UTF8.self)
            buffer.removeSubrange(...nl)
            terminalRestore=line=="restored"
            guard input != nil else{continue}
            switch line {
            case "adjusting":state = .adjusting
            case "releasing":state = .restoring
            case "active":state = .active
            case "idle":
                state = .idle
                guard timer==nil else{continue}
                let clock=Timer(timeInterval:0.42,repeats:true){[weak self]_ in self?.beat()}
                timer=clock
                RunLoop.main.add(clock,forMode:.common)
                beat()
            case "recovery":state = .recovery
            default:break
            }
        }
        if buffer.count>1024 {finish()}
    }
    private func beat(){
        guard let input,child?.isRunning==true,target==running else{finish();return}
        do {try input.write(contentsOf:Data("live\n".utf8))}catch{finish()}
    }
    private func closeInput(){
        timer?.invalidate();timer=nil
        try? input?.close()
        input=nil
    }
    private func finish(){
        if input != nil {state = .restoring}
        closeInput()
    }
    deinit {closeInput()}
}
