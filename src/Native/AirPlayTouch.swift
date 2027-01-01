import AppKit

struct AirPlayStatus:Equatable {
    enum Step:Equatable {case ready,connecting,linked,unavailable(String)}
    let summary:String
    let step:Step
    var label:String {
        switch step {
        case .ready:return "等待平板连接触控"
        case .connecting:return "正在关联触控"
        case .linked:return "触控已就绪"
        case .unavailable:return "触控暂不可用"
        }
    }
    var detail:String {
        switch step {
        case .ready:return "已配对的平板默认自动开启触控。若已关闭，可在平板右下角手动开启。"
        case .connecting:return "正在核对平板和扩展屏，请保持投屏和蓝牙连接。"
        case .linked:return "可直接点按或滑动。在平板右下角的「触控设置」里可以关闭触控。"
        case .unavailable(let text):return text
        }
    }
}

// A system AirPlay display is never a PadStream display. No USB startup,
// virtual display, window placement or capture is needed for this path.
final class AirPlayTouch {
    private weak var owner:Coordinator?
    private var timer:Timer?
    private var display:AirDisplay?
    private var peer:LANPeer?
    private var link:AirTouchLink?
    private var listenerFailures=0
    private var retryListenerAt:TimeInterval=0
    private var request:AirTouchRequest?
    private var attachment:TouchAttachment?
    private var lastError:String?
    private var deadline:TimeInterval=0
    private var proofRunning=false
    private var nextProof:TimeInterval=0
    private var now:TimeInterval{ProcessInfo.processInfo.systemUptime}
    private let hid=Bundle.main.url(forResource:"PadTouch",withExtension:"hid").flatMap{try? Data(contentsOf:$0)}
    init(_ owner:Coordinator){self.owner=owner}

    private func report(_ status:AirPlayStatus?) {
        guard let owner,status != owner.model.air else{return}
        if owner.model.air==nil && status != nil{owner.model.message=nil}
        owner.model.air=status
        owner.item?.button?.toolTip=status.map{"MorkSidePad · AirPlay · "+$0.label} ?? "MorkSidePad · 未连接"
    }
    private func show(_ step:AirPlayStatus.Step){
        report(AirPlayStatus(summary:display?.summary ?? "AirPlay",step:step))
    }
    private func releaseRequest(){
        request=nil
        attachment?.stop();attachment=nil
        proofRunning=false;nextProof=0
    }
    private func reset(){
        link?.stop();link=nil
        listenerFailures=0;retryListenerAt=0
        releaseRequest()
        lastError=nil;display=nil;peer=nil
    }
    func stop(){
        timer?.invalidate();timer=nil
        reset()
        report(nil)
    }
    private var available:Bool{
        guard let owner else{return false}
        return !owner.active && !owner.shuttingDown && !owner.cleaning && !owner.attaching &&
            owner.phase == .offline && !owner.model.trial.running && !owner.model.wireless.busy
    }
    // Invoked by display notifications and by a low-rate timer only while
    // the AirPlay receiver is visible. Re-evaluate any retained HID on return.
    func sync(){
        guard available else{return stop()}
        let screens=AirDisplay.screens()
        guard !screens.isEmpty else{return stop()}
        if timer==nil {
            let t=Timer(timeInterval:1,repeats:true){[weak self] _ in self?.sync()}
            t.tolerance=0.2
            RunLoop.main.add(t,forMode:.common);timer=t
        }
        guard #available(macOS 27.0,*) else{
            reset();show(.unavailable("系统直触需要 macOS 27 或更高版本。"));return
        }
        guard let current=AirDisplay.current(screens),NativeTrial.consoleReady,screenID()==nil else{
            reset();show(.unavailable("请解锁 Mac，将平板 设为横向扩展屏，保留 Mac 主屏。"));return
        }
        let paired=LANPeer.saved
        if current != display || paired != peer {
            reset();display=current;peer=paired
        }
        guard let paired else{
            show(.unavailable("请先在 MorkSidePad 完成一次无线配对，然后重新投屏。"));return
        }
        guard let hid,hid.count==247 else{show(.unavailable("缺少触控组件，请重新安装 MorkSidePad。"));return}
        if link==nil && now>=retryListenerAt {
            lastError=nil
            let channel=AirTouchLink(peer:paired,onRequest:{[weak self] job in
                guard let self else{job.finish(false);return}
                self.begin(job,current,paired,hid)
            },onFailure:{[weak self] text in self?.transportFailed(text)})
            link=channel
            channel.start()
        }
        guard request==nil else{return}
        let check=TouchAttachment(descriptor:hid,target:current.uuid,expectedPeer:RememberedPad.read()?.tablet)
        switch check.existing(){
        case .linked:lastError=nil;show(.linked)
        case .pending,.ambiguous,.rejected:show(.unavailable("请先在平板断开已有的蓝牙触控，再点「开启触控」。"))
        default:show(lastError.map(AirPlayStatus.Step.unavailable) ?? .ready)
        }
    }
    func retry(){
        guard request==nil else{return}
        reset();sync()
    }
    private func valid(_ current:AirDisplay,_ paired:LANPeer)->Bool{
        available && NativeTrial.consoleReady && current==display && paired==peer &&
            AirDisplay.current()==current && screenID()==nil && LANPeer.saved==paired
    }
    private func fail(_ message:String){
        request?.finish(false)
        releaseRequest()
        lastError=message
        show(.unavailable(message))
    }
    // Reopen only the UDP listener. Never replay a request or its HID setup.
    private func transportFailed(_ message:String){
        guard let channel=link else{return}
        if !channel.hasListener {
            link=nil
            let delays:[TimeInterval]=[1,2,4]
            retryListenerAt=listenerFailures<delays.count ? now+delays[listenerFailures]:.infinity
            listenerFailures+=1
        }
        fail(message)
    }
    private func begin(_ job:AirTouchRequest,_ current:AirDisplay,_ paired:LANPeer,_ hid:Data){
        guard request==nil,!job.cancelled,valid(current,paired) else{job.finish(false);return}
        listenerFailures=0
        request=job;lastError=nil;show(.connecting)
        DispatchQueue.global(qos:.userInitiated).async { [weak self,weak job] in
            let address=RememberedPad.currentMac()
            DispatchQueue.main.async {
                guard let self,let job,self.request===job else{return}
                guard !job.cancelled,self.valid(current,paired) else{return self.fail("投屏已变化，请在平板重新开启触控。")}
                let saved=RememberedPad.read()
                guard let address,saved==nil || saved?.mac==address else{return self.fail("请检查 Mac 蓝牙和原来的平板配对。")}
                let digest=Data(RememberedPad.hostDigest(address))
                let match=TouchAttachment(descriptor:hid,target:current.uuid,expectedPeer:saved?.tablet)
                self.attachment=match
                guard digest.count==32,match.existing() == .gone,match.arm() else{
                    return self.fail("请先断开已有的蓝牙触控，再点「开启触控」。")
                }
                // Subscribe before asking Android to publish its digitizer.
                self.deadline=self.now+17
                job.arm(digest)
                self.poll(job,current,paired)
            }
        }
    }
    private func poll(_ job:AirTouchRequest,_ current:AirDisplay,_ paired:LANPeer){
        guard request===job,let attachment else{return}
        guard !job.cancelled,now<deadline,valid(current,paired) else{
            return fail("触控连接已停止。请确认两端蓝牙已配对，再在平板上重试。")
        }
        switch attachment.read() {
        case .rejected,.gone,.ambiguous:
            return fail("未能确认唯一的蓝牙触摸屏。请检查平板连接后重试。")
        case .linked:
            if !proofRunning && now>=nextProof {
                proofRunning=true
                let helper=appDir.appendingPathComponent("PadProof")
                DispatchQueue.global(qos:.userInitiated).async { [weak self,weak job] in
                    let ready=command(helper,current.proofArguments,timeout:2).ok
                    DispatchQueue.main.async {
                        guard let self,let job,self.request===job else{return}
                        self.proofRunning=false;self.nextProof=self.now+0.35
                        guard ready,!job.cancelled,self.now<self.deadline,self.valid(current,paired),
                              attachment.read() == .linked,attachment.existing() == .linked else{return}
                        job.finish(true)
                        self.releaseRequest()
                        self.show(.linked)
                    }
                }
            }
        default:break
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12){ [weak self,weak job] in
            if let job{self?.poll(job,current,paired)}
        }
    }
}
