import AppKit
import Combine

final class NativeTrial:ObservableObject {
    enum Phase {case idle,starting,testing,verified,activating,live}
    @Published private(set) var phase=Phase.idle
    private static let intro="画面走 USB，触控走蓝牙。若平板列表没有这台 Mac，先在两端蓝牙设置中配对。"
    @Published private(set) var note=NativeTrial.intro
    @Published private(set) var upgrade=false
    @Published private(set) var tunedReceiver=false
    @Published private(set) var canScroll=false
    @Published private(set) var remembered=RememberedPad.read() != nil
    @Published private(set) var restoring=false
    @Published private(set) var remembering=false
    private var restoredProfile:RememberedPad?
    private var autoDue:Double?
    private var restoreRetried=false
    private var paused=false,savedThisSession=false
    private var checking=false
    func inspect(_ model:PanelState){
        guard !running,!checking,model.live.ready,model.live.enhanced else{return}
        checking=true
        worker.async{[weak self] in
            let digest=isTablet() ? Receiver.touch.installedDigest:nil
            let version=digest.flatMap{Receiver.trialProtocol($0)}
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.checking=false
                guard !self.running,let digest,model.live.ready,version != nil || Receiver.touch.supportedDigests.contains(digest) else{return}
                self.tunedReceiver=version==23
                if version == nil {
                    self.upgrade=true
                    self.message("请通过 USB 更新平板端，重新连接后即可使用系统直触。")
                }else if self.upgrade{
                    self.upgrade=false
                    self.message(Self.intro)
                }
            }
        }
    }
    var running:Bool{phase != .idle}
    private let worker=DispatchQueue(label:"local.padside.touch-trial",qos:.userInitiated)
    private weak var state:PanelState?
    private var attachment:TouchAttachment?
    private var target:PadTarget?
    private var proof:ProofSession?
    private let helperURL:URL
    private let descriptorURL:URL?
    init(helperURL:URL=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/PadProof"),
         descriptorURL:URL?=Bundle.main.url(forResource:"PadTouch",withExtension:"hid")){
        self.helperURL=helperURL; self.descriptorURL=descriptorURL
    }
    private var trialID:UUID?
    private var started=0.0,connected=0.0,phaseSince=0.0
    private lazy var hostLabel=Host.current().localizedName.map{"「\($0)」"} ?? "这台 Mac"
    private var lastStep=0,attempts=0
    private var retryAt=0.0
    private var now:Double{ProcessInfo.processInfo.systemUptime}
    private func message(_ text:String){if note != text{note=text}}

    func scheduleRestore(fresh:Bool=false){
        if fresh{paused=false;restoreRetried=false}
        guard remembered,!paused else{return}
        autoDue=now+1.35
    }
    static var consoleReady:Bool{
        let session=CGSessionCopyCurrentDictionary() as? [String:Any]
        return session?[kCGSessionOnConsoleKey as String] as? Bool == true &&
               session?["CGSSessionScreenIsLocked"] as? Bool != true
    }
    func resumeIfReady(_ model:PanelState){
        guard let due=autoDue,now>=due else{return}
        guard now-due<90,!paused,remembered else{autoDue=nil;return}
        guard !running,model.live.ready,!model.live.busy,model.live.enhanced,
              model.options.mode == .direct,let screen=PadTarget()?.screen else{return}
        guard Self.consoleReady else{return}
        if #available(macOS 27.0,*),screen.touchCapabilities.contains(.multiTouch){return}
        autoDue=nil
        start(model)
    }
    func stopByUser(){
        paused=true;autoDue=nil
        end("已停用系统直触。可随时再次开启。")
    }
    func forget(){
        do {
            let path=RememberedPad.location
            if FileManager.default.fileExists(atPath:path.path){try FileManager.default.removeItem(at:path)}
        }catch{message("未能移除设备记录，请检查本机文件权限。");return}
        remembered=false;autoDue=nil;paused=true
        if running{end("已忘记这台平板。下次使用系统直触需要手指验证。")}
        else{message("已忘记这台平板。下次使用系统直触需要手指验证。")}
    }
    var canRemember:Bool {phase == .live && !restoring && !savedThisSession && tunedReceiver}
    func remember(){
        guard !remembering,canRemember,
              let trialID,let target,let url=descriptorURL,let hid=try? Data(contentsOf:url) else{return}
        let previous=RememberedPad.read()
        guard remembered == (previous != nil) else{message("设备记录已变化，请再验证。");return}
        remembering=true
        workerForMemory.async{[weak self] in
            let saved=Receiver.supportsRecall() ? RememberedPad.capture(target,hid:hid):nil
            DispatchQueue.main.async {
                guard let self else{return}
                self.remembering=false
                guard self.trialID==trialID else{return}
                guard self.canRemember,let saved,previous==RememberedPad.read(),
                      self.remembered == (previous != nil),target.screen != nil,
                      saved.screenMatches(target,hid:hid),self.attachment?.matchesPeer(saved.tablet)==true else{
                    self.message("本次直触状态已改变或设备不支持记忆。");return
                }
                let record:RememberedPad
                if let previous {
                    guard let updated=previous.addingVerifiedMode(saved) else{
                        self.message("当前设备与原记录不一致，未修改原有验证。");return
                    }
                    record=updated
                }else{record=saved}
                do{try record.store();self.remembered=true;self.savedThisSession=true;self.message("已记住这两台设备和本次显示模式，重连后会自动恢复直触。")}
                catch{self.message("本机未能保存设备记录。")}
            }
        }
    }
    private let workerForMemory=DispatchQueue(label:"local.padside.trust",qos:.userInitiated)
    func start(_ model:PanelState,manual:Bool=false){
        guard !running,Self.consoleReady else{return}
        upgrade=false;tunedReceiver=false;autoDue=nil;paused=false
        guard #available(macOS 27.0,*) else{message("系统直触需要 macOS 27 或更高版本。");return}
        guard let owner=model.owner,let link=owner.link,model.live.ready,!model.live.busy,
              model.live.enhanced,model.options.mode == .direct else{message("请连接平板并选择「兼容触控」。");return}
        guard let display=PadTarget(),let screen=display.screen else{message("请将平板横放，使用独立扩展桌面。");return}
        guard !screen.touchCapabilities.contains(.multiTouch) else{
            message("此屏幕已有触控设备。请先断开已有设备，避免重复输入。");return
        }
        guard let url=descriptorURL,
              let raw=try? Data(contentsOf:url),raw.count>64 else{message("缺少触摸设备描述。");return}
        let profile=manual ? nil:RememberedPad.read()
        if let profile,!profile.screenMatches(display,hid:raw){
            message("显示模式与记忆不一致。可点「重新验证」进行本次手指验证。");return
        }
        if remembered && !manual && profile==nil {remembered=false;message("设备记录不可用，请重新验证。");return}
        let match=TouchAttachment(descriptor:raw,target:display.uuid,expectedPeer:profile?.tablet)
        guard match.arm() else{match.stop();message("未能监听新的触摸设备。");return}
        restoring=profile != nil;restoredProfile=profile
        self.state=model
        owner.practice?.close()
        owner.moveSettingsOffTablet(screen)
        attachment=match;target=display;started=now;connected=0;phaseSince=started;lastStep=0;attempts=0;retryAt=0
        phase = .starting
        message(restoring ? "正在检查已记住的平板、蓝牙配对和显示模式…":"正在检查平板接收端和 USB 连接…")
        let id=UUID()
        trialID=id
        let transport=TrialTransport(viewer:link.viewerPort,reverseName:link.reverseName,host:owner.port,restore:profile,target:display,descriptor:raw)
        worker.async{[weak self] in
            var lost=false
            let supportsScroll=(Receiver.touch.versionCode ?? 0)>=26
            let reason=transport.run(valid:{ DispatchQueue.main.sync{self?.trialID==id} },
                settings:{
                    DispatchQueue.main.sync {
                        guard let self,self.trialID==id,let target=self.target else{return []}
                        if !self.tunedReceiver{self.tunedReceiver=true}
                        var layout=TouchLayout.read(target)
                        if self.canScroll != supportsScroll {self.canScroll=supportsScroll}
                        if self.phase == .live, supportsScroll, self.state?.live.touchReady==true,
                           self.state?.options.mode == .direct, layout.count==6,
                           UserDefaults.standard.object(forKey:TouchLayout.scrollKey) as? Bool ?? true {
                            layout[5] |= 16
                        }
                        if self.remembered && self.phase == .live && (self.restoring || self.savedThisSession) && layout.count==6 {
                            layout[5] |= 8
                        }
                        return layout
                    }
                },
                step:{ response in
                    DispatchQueue.main.sync {
                        guard let self,self.trialID==id else{return .stop}
                        return self.update(response)
                    }
                },bluetoothLost:{lost=true})
            let interrupted=lost
            DispatchQueue.main.async{[weak self] in
                guard let self,self.trialID==id else{return}
                // Android can report an old HID disconnect while the remembered
                // viewer is reattaching. Retry once after it settles. Never
                // retry a missing permission, unknown peer, test or live loss.
                let retry=interrupted && self.restoring && self.phase == .starting &&
                    self.remembered && !self.paused && !self.restoreRetried &&
                    self.state?.live.enhanced == true && self.state?.live.ready == true
                self.end(reason)
                if retry {
                    self.restoreRetried=true
                    self.autoDue=self.now+2.5
                    self.message("蓝牙尚未就绪，将重试一次。当前可用 USB 兼容触控。")
                }
            }
        }
    }
    func end(_ reason:String="已返回 USB 兼容触控。"){
        guard running else{return}
        trialID=nil;canEnable=false;state?.systemInput=false
        if reason.contains("通过 USB 更新平板端"){upgrade=true}
        proof?.close();proof=nil
        attachment?.stop();attachment=nil
        target=nil;restoredProfile=nil;restoring=false;savedThisSession=false;lastStep=0;phase = .idle;message(reason)
    }
    func settingsClosed(){if running && !restoring && phase != .live{end("验证未完成，已返回 USB 兼容触控。")}}
    func check(_ status:LiveStatus){
        if running && (!status.ready || status.busy || !status.enhanced || state?.options.mode != .direct) {
            end("副屏状态已改变，已结束系统触控。")
        }
    }
    private func abort(_ reason:String)->ContactStage{end(reason);return .stop}
    private func onStep(_ step:Int){
        guard phase == .testing else{return}
        if step==3{
            phase = .verified;phaseSince=now
            message("两个位置及双指移动均通过。正在暂停平板输入，请稍候…")
        }else{
            message(step==1 ? "已收到第一个直接触点，请轻点第二个圆点。":"两个位置正确，请用两指向外拉开再松手。")
        }
    }
    @Published private(set) var canEnable=false
    func enable(){
        guard phase == .verified,canEnable else{return}
        canEnable=false
        phase = .activating;phaseSince=now
        message("正在确认系统触控…")
    }
    private func update(_ response:PadReply)->ContactStage{
        guard #available(macOS 27.0,*),let state,state.live.ready,!state.live.busy,
              state.options.mode == .direct,let target,target.screen != nil,let attachment
            else{return abort("屏幕、分辨率或连接发生变化，已停止系统触控。")}
        let status=attachment.read()
        switch status {
        case .ambiguous:return abort("检测到多个同类设备，未启用触控。")
        case .rejected:return abort("macOS 未接受副屏关联。仍可使用 USB 兼容触控。")
        case .gone:return abort("蓝牙触摸设备已断开。")
        default:break
        }
        if phase == .starting {
            guard now-started<180 else{return abort("等待平板操作超时，已退出测试。")}
            guard response.stage == .waiting else{return abort("平板测试状态异常，已退出。")}
            if response.state<3{
                let prompts=["请在平板确认系统直触。若系统询问，请允许连接附近的设备。","请在平板上选择\(hostLabel)。列表仅显示已配对的电脑。","正在连接平板的蓝牙触摸设备…"]
                message(restoring && response.state==1 ? "请在平板确认记住这台 Mac，后续连接会自动恢复。":prompts[Int(response.state)])
                return .waiting
            }
            if connected==0 {connected=now}
            if now-connected>9{
                if status == .unmatched{return abort("蓝牙设备指纹未匹配，未向桌面发送触控。")}
                if status == .linked{return abort("副屏已关联，但系统没有报告多点触控。请重新测试。")}
                return abort("蓝牙已连接，Mac 未发现匹配的触摸屏。未启用系统触控。")
            }
            message("蓝牙已连接，正在核对触摸设备和副屏。")
            guard status == .linked,now-connected>=0.35,now>=retryAt else{return .waiting}
            if proof==nil {
                if let profile=restoredProfile {
                    guard profile==RememberedPad.read(),attachment.matchesPeer(profile.tablet) else{
                        return abort("触摸设备与已记住的平板不符。已停止恢复。")
                    }
                }
                guard attempts<4,let session=ProofSession(target:target,executable:helperURL,monitorOnly:restoring) else{
                    return abort("系统触控验证窗口未能启动，已恢复兼容触控。")
                }
                attempts+=1;proof=session
            }
            switch proof?.poll(restoring ? .hide:.wait) {
            case .active where restoring:
                phase = .activating;phaseSince=now
                message("已核对设备、画面和多点触控。正在恢复…")
                return .hold
            case .first where !restoring:
                phase = .testing;phaseSince=now
                message("请在副屏按提示轻点两个位置，再双指拉开。")
                return .test
            case .waiting:return .waiting
            case .failed,.unavailable:
                proof?.close();proof=nil;retryAt=now+0.6
                if attempts>=4{return abort("无法从系统确认副屏的多点触控能力，未发送手指输入。")}
                return .waiting
            case .obscured:return abort("测试区域被遮挡，已停止发送触点。")
            default:return abort("触控验证状态异常，已停止测试。")
            }
        }
        guard response.state==3,status == .linked,let proof else{
            return abort("副屏失去触控连接，已回到兼容模式。")
        }
        let hiding=(phase == .activating || phase == .live)
        let result=proof.poll(hiding ? .hide : (response.stage == .waiting ? .wait:.accept))
        if result == .obscured{return abort("测试区域被遮挡，已停止发送触点。")}
        guard result.step != nil || (hiding && result == .active) else {
            return abort("副屏触控验证窗口已关闭或屏幕状态已改变。")
        }
        if phase == .testing,let step=result.step,step>lastStep {
            lastStep=step;onStep(step)
        }
        switch phase {
        case .testing:
            guard now-phaseSince<90 else{return abort("测试超时，未收到两个正确位置和双指移动。")}
            return .test
        case .verified:
            guard now-phaseSince<60 else{return abort("未确认启用。已返回 USB 兼容触控。")}
            if response.stage == .hold && !canEnable{
                canEnable=true;message("已验证系统直触和双指移动。点击「本次启用」后可操作整个副屏。")
            }
            return .hold
        case .activating:
            guard now-phaseSince<3 else{return abort("平板未确认启用。")}
            guard result == .active else{return .hold}
            if restoring && response.stage == .waiting{return .hold}
            if response.stage == .live{
                phase = .live;state.systemInput=true
                message(restoring ? "已自动恢复系统直触。切换平板应用或拔线即停止。":"本次连接使用系统直触。断线、切换应用或更改显示模式会恢复兼容触控。")
            }
            return .live
        case .live:
            guard response.stage == .live else{return abort("触控状态已改变。")}
            return .live
        default:return .stop
        }
    }
}
