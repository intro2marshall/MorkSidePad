import AppKit

// Validation runs beside the USB session. Only an authenticated video handoff
// may change touch input, audio routing or the virtual display's stream.
struct WirelessStatus:Equatable {
    enum Step {case idle,pairing,authorizing,starting,live,retrying,returning}
    var step:Step = .idle
    var paired=LANPeer.saved != nil
    var invitation=WirelessPairDisplay()
    var manualAddress=""
    var waitingForUnlock=false
    var sent:UInt64=0
    var quality:WirelessQuality?
    var attempt:Int=0
    var busy:Bool {step != .idle && step != .live}
    var verifying:Bool {step == .pairing || step == .authorizing}
    var usingLAN:Bool {step != .idle && !verifying}
    var title:String {
        switch step {
        case .idle:return "局域网无线"
        case .pairing:return invitation.inProgress ? "无线配对…":"通过 USB 配对…"
        case .authorizing:return "验证局域网连接…"
        case .starting:return "正在连接无线副屏…"
        case .live:return "无线已连接"
        case .retrying:return "正在重新连接…"
        case .returning:return "正在检查 USB…"
        }
    }
}

final class PairRequest {
    private let lock=NSLock()
    private var running=true
    var enrollment:LANEnrollment?
    var waitingForRestore=false // main thread only
    func valid()->Bool{lock.lock();defer{lock.unlock()};return running}
    func cancel(){
        lock.lock();running=false;lock.unlock()
        enrollment?.cancel();enrollment=nil
    }
}

extension Coordinator {
    func cancelUnlockWait(){
        unlockWait?.cancel()
        unlockWait=nil
        if model.wireless.waitingForUnlock {model.wireless.waitingForUnlock=false}
    }

    func permitUnlockAttempt(_ session:WirelessUnlock)->Bool {
        !shuttingDown && !cleaning && !attaching && !changingScale && link==nil &&
        session.peer==LANPeer.saved && model.air==nil && AirDisplay.screens().isEmpty &&
        NativeTrial.consoleReady && CGDisplayIsAsleep(CGMainDisplayID())==0
    }

    // Start listening only after the previous worker and display are gone.
    // An immediate unlock is still discoverable via the Pad's live service.
    func listenForUnlock(){
        guard let wait=unlockWait else{return}
        guard canStartWireless(),LANPeer.saved==wait.peer else{cancelUnlockWait();return}
        wait.watch { [weak self,weak wait] found in
            guard let self,let wait,self.unlockWait===wait else{return}
            cancelUnlockWait()
            guard found,canStartWireless(),permitUnlockAttempt(wait) else{return}
            unlockAttempt=wait
            model.message=nil
            phase = .connecting
            probeWireless(wait.peer)
        }
    }

    // A stale, disconnected wireless display can otherwise hold the
    // controller for the entire retry budget after switching to AirPlay.
    func retireWirelessRetryForAirPlay()->Bool {
        guard active,link==nil,!shuttingDown,!cleaning,!attaching,
              model.wireless.step == .retrying,AirDisplay.current() != nil else{return false}
        cleanup()
        return true
    }

    private func canStartWireless()->Bool {
        guard !shuttingDown,!cleaning,!attaching,!changingScale,model.wireless.step == .idle else{return false}
        if phase == .offline {return !active && screenID()==nil && AirDisplay.screens().isEmpty}
        return phase == .ready && verifiedConnection && link != nil && currentClient == .touch && active
    }

    var wifiPairSnapshot:[String:Any] {
        var value=model.wireless.invitation.snapshot
        let saved=LANPeer.saved
        if !model.wireless.invitation.inProgress,let name=LANPeer.displayName(saved?.deviceName) {
            value["pairName"]=name
        }
        value["wifiComputerID"]=saved?.clientHint?.prefix(6)
            .map{String(format:"%02X",$0)}.joined() ?? ""
        return value
    }

    @discardableResult
    func wifiPairAction(_ action:String,_ value:String)->Bool {
        switch action {
        case "pairStart":startEnrollment()
        case "pairSelect":pairRequest?.enrollment?.select(value)
        case "pairConfirm":
            let current=model.wireless.invitation
            guard current.matchesConfirmation(value) else{return true}
            pairRequest?.enrollment?.confirm()
        case "pairCancel":
            if pairRequest?.enrollment != nil {cancelWireless()}
            else{model.wireless.invitation=WirelessPairDisplay()}
        default:return false
        }
        return true
    }

    private func startEnrollment(){
        guard canStartWireless(),phase == .offline,NativeTrial.consoleReady,model.air==nil,
              CGDisplayIsAsleep(CGMainDisplayID())==0 else{
            model.message="请先解锁 Mac 并断开当前副屏，再开始无线配对。"
            return
        }
        cancelUnlockWait()
        let job=PairRequest()
        pairRequest=job
        model.message=nil
        model.wireless.step = .pairing
        let run=LANEnrollment(active:{ [weak self,weak job] in
            guard let self,let job,pairRequest===job,job.valid() else{return false}
            return !shuttingDown && !cleaning && !attaching && !active && phase == .offline &&
                model.air==nil && NativeTrial.consoleReady && CGDisplayIsAsleep(CGMainDisplayID())==0
        },change:{ [weak self,weak job] view in
            guard let self,let job,pairRequest===job,job.valid() else{return}
            model.wireless.invitation=view
            publish()
        },finish:{ [weak self,weak job] peer,detail in
            guard let self,let job,pairRequest===job,job.valid() else{return}
            self.pairRequest=nil
            job.cancel()
            self.model.wireless.step = .idle
            self.model.wireless.manualAddress=""
            do {
                guard let peer else{
                    self.model.wireless.invitation=WirelessPairDisplay(step:.failed,detail:detail)
                    self.publish()
                    return
                }
                guard self.canStartWireless(),self.phase == .offline,NativeTrial.consoleReady else{throw PairError.invalid}
                try peer.save()
                self.model.wireless.paired=true
                self.model.wireless.invitation=WirelessPairDisplay(step:.done,detail:detail)
                self.phase = .connecting
                self.probeWireless(peer)
            }catch{
                self.model.wireless.invitation=WirelessPairDisplay(step:.failed,
                    detail:(error as? PairError)?.message ?? PairError.invalid.message)
                self.publish()
            }
        })
        job.enrollment=run
        run.start()
    }

    func connectWireless(){
        guard canStartWireless() else{return}
        cancelUnlockWait()
        model.message=nil
        if phase == .offline {
            guard let peer=LANPeer.saved else{return startEnrollment()}
            phase = .connecting
            probeWireless(peer)
            return
        }
        model.wireless.invitation=WirelessPairDisplay()
        guard let transportID=link?.transportID else{return rejectWireless(PairError.usb.message)}
        let viewer=viewerPort,job=PairRequest()
        pairRequest=job
        model.wireless.step = .pairing
        if model.gestureLease.hasSession {
            guard let source=WirelessUSBSource(link,hostPort:port,tabletID:usbTablet?.transportID),
                  usbTablet?.gestureEligible==true,canUseUSBSource(source) else{
                rejectWireless("无法确认当前 USB 画面，已取消切换。")
                return
            }
            wirelessUSBSource=source
            job.waitingForRestore=true
            model.message="正在恢复小米导航，等待 USB 画面稳定。"
            let deadline=ProcessInfo.processInfo.systemUptime+16
            DispatchQueue.main.asyncAfter(deadline:.now()+16){ [weak self,weak job] in
                guard let self,let job,self.pairRequest===job,job.waitingForRestore,job.valid() else{return}
                self.rejectWireless("等待小米导航和 USB 画面恢复超时，请确认平板已解锁并保持全屏。")
            }
            model.gestureLease.releaseForWiFi(viewer:viewer,transportID:transportID){ [weak self,weak job] restored in
                guard let self,let job,self.pairRequest===job,job.valid() else{return}
                guard restored else{return self.rejectWireless("无法确认小米导航已恢复，已取消切换。")}
                self.usbQueue.async { [weak self] in
                    let ready=source.rendered(until:deadline,valid:job.valid)
                    DispatchQueue.main.async {
                        guard let self,self.pairRequest===job,job.valid(),job.waitingForRestore else{return}
                        job.waitingForRestore=false
                        guard ready,self.canUseUSBSource(source),screenID() != nil,
                              ProcessInfo.processInfo.systemUptime<deadline else{
                            self.rejectWireless("未确认原来的 USB 画面，请检查平板、数据线和全屏状态。")
                            return
                        }
                        self.model.message=nil
                        self.beginUSBPairing(job,viewer,transportID)
                    }
                }
            }
            publish()
            return
        }
        guard !model.gestureLease.needsRecovery(transportID) || usbTablet?.gestureEligible != true else{
            rejectWireless("请先确认小米导航已恢复，再切换到无线。")
            return
        }
        beginUSBPairing(job,viewer,transportID)
    }

    private func canUseUSBSource(_ source:WirelessUSBSource)->Bool {
        !shuttingDown && !cleaning && !attaching && !changingScale && active && phase == .ready &&
            currentClient == .touch && verifiedConnection && NativeTrial.consoleReady &&
            CGDisplayIsAsleep(CGMainDisplayID())==0 &&
            source.matches(link,hostPort:port,tabletID:usbTablet?.transportID)
    }

    func cancelUSBHandoffOnLock(){
        guard wirelessUSBSource != nil,model.wireless.verifying else{return}
        rejectWireless("Mac 已锁定，已取消无线切换。")
    }

    private func beginUSBPairing(_ job:PairRequest,_ viewer:UInt16,_ transportID:UInt64){
        publish()
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=Result {try LANPeer.pair(viewer:viewer,transportID:transportID,valid:job.valid)}
            DispatchQueue.main.async {
                guard let self,self.pairRequest === job,job.valid(),!self.shuttingDown,!self.cleaning else{return}
                self.pairRequest=nil
                do {
                    var peer=try result.get()
                    if let source=self.wirelessUSBSource,!self.canUseUSBSource(source){throw PairError.usb}
                    guard self.phase == .ready,self.link?.viewerPort==viewer,self.link?.transportID==transportID else{throw PairError.usb}
                    peer.deviceName=LANPeer.displayName(self.usbTablet?.name) ?? LANPeer.saved?.deviceName
                    try peer.save()
                    self.model.wireless.paired=true
                    self.probeWireless(peer)
                }catch{self.rejectWireless((error as? PairError)?.message ?? PairError.invalid.message)}
            }
        }
    }

    private func probeWireless(_ peer:LANPeer){
        guard NativeTrial.consoleReady, !attaching,!changingScale, active ? (phase == .ready && link != nil) : screenID()==nil
        else{return rejectWireless("屏幕或连接状态已变动，请解锁后重试。")}
        // Use the same authenticated TLS connection for verification and
        // streaming. No second keychain confirmation or gap between sockets.
        model.wireless.step = .authorizing
        currentClient = .touch
        publish()
        if active { startWirelessStream(peer) }
        else { prepare() }
    }

    func cancelWireless(){
        if unlockWait != nil {cancelUnlockWait();return}
        guard model.wireless.verifying || model.wireless.step == .retrying || unlockAttempt != nil else{return}
        rejectWireless(nil)
    }

    private func cancelRetries(){
        wifiRetry?.cancel();wifiRetry=nil
        wifiExpiry?.cancel();wifiExpiry=nil
        model.wireless.attempt=0
    }

    func resetWireless(){
        cancelUnlockWait()
        unlockAttempt=nil
        cancelRetries()
        lanRecovery=LANRecovery()
        pairRequest?.cancel();pairRequest=nil
        wirelessUSBSource=nil
        lanClient.stop()
        model.wireless=WirelessStatus()
    }

    private func rejectWireless(_ reason:String?){
        if active && link == nil {
            model.message=reason
            cleanup()
            return
        }
        let restoreTouch=wirelessUSBSource != nil
        resetWireless()
        if restoreTouch,active,link != nil {model.trial.scheduleRestore()}
        if !active {phase = .offline}
        model.message=reason.map{ $0 + (active && link != nil ? " 已保留 USB 连接。" : "") }
        publish()
    }

    // Reuse only the paired peer. Do not reconnect after cancellation,
    // permission denial, lock, sleep or a replaced controller.
    private func waitForWireless(_ peer:LANPeer)->Bool {
        let now=ProcessInfo.processInfo.systemUptime
        guard link==nil,active,AirDisplay.current()==nil,NativeTrial.consoleReady,CGDisplayIsAsleep(CGMainDisplayID())==0,
              let delay=lanRecovery.delay(at:now),let limit=lanRecovery.until else{return false}
        let currentPort=port
        model.wireless.step = .retrying
        model.wireless.attempt=lanRecovery.attempts
        model.stats=nil
        publish()
        if wifiExpiry == nil {
            let expire=DispatchWorkItem { [weak self] in
                guard let self,!shuttingDown,!cleaning,port==currentPort,
                      model.wireless.step == .retrying else{return}
                model.message="未能自动重连。请在平板打开 MorkSidePad，再点无线连接。"
                cleanup()
            }
            wifiExpiry=expire
            DispatchQueue.main.asyncAfter(deadline:.now()+max(0,limit-now),execute:expire)
        }
        let retry=DispatchWorkItem { [weak self] in
            guard let self,!shuttingDown,!cleaning,port==currentPort,active,
                  model.wireless.step == .retrying else{return}
            guard NativeTrial.consoleReady,CGDisplayIsAsleep(CGMainDisplayID())==0,
                  lanRecovery.canStart(at:ProcessInfo.processInfo.systemUptime) else{
                model.message="重连已停止，请解锁后重新连接。"
                cleanup()
                return
            }
            startWirelessStream(peer)
        }
        wifiRetry=retry
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:retry)
        return true
    }

    func wirelessMirrorIsOnline()->Bool {
        let main=CGMainDisplayID()
        var ids=[CGDirectDisplayID](repeating:0,count:32),count:UInt32=0
        guard CGDisplayIsBuiltin(main) != 0,CGGetOnlineDisplayList(32,&ids,&count) == .success else{return false}
        return ids.prefix(Int(count)).contains {
            $0 != main && CGDisplayIsBuiltin($0)==0 && CGDisplayMirrorsDisplay($0)==main &&
            CGDisplayVendorNumber($0)==0x4D45 && CGDisplayModelNumber($0)==0x0606 && CGDisplaySerialNumber($0)==0x06060307
        }
    }
    private func desktopCommand(_ action:UInt8,_ source:UInt16,_ mirror:Bool,_ reply:@escaping(UInt8)->Void) {
        guard active,!shuttingDown,!cleaning,!attaching,!changingScale,!lanClient.switching,
              model.wireless.step == .live,phase == .ready,verifiedConnection,link==nil,
              mirror==lanClient.mirrored,model.options.gesturesEnabled,model.wireless.paired,
              NativeTrial.consoleReady,CGDisplayIsAsleep(CGMainDisplayID())==0 else{return reply(6)}
        guard !model.flick.busy,
              CGEventSource.flagsState(.combinedSessionState).intersection([.maskShift,.maskCommand,.maskControl,.maskAlternate,.maskSecondaryFn]).isEmpty,
              !CGEventSource.buttonState(.combinedSessionState,button:.left),
              !CGEventSource.buttonState(.combinedSessionState,button:.right) else{return reply(6)}
        if action==14 || action==15 {
            guard !mirror else{return reply(4)}
            model.flick.tabletMove(toPad:action==14,completion:reply)
            return
        }
        guard action==16,source>1024,worker?.isRunning==true,let desktopPipe,
              CGDisplayIsBuiltin(CGMainDisplayID()) != 0,
              mirror ? wirelessMirrorIsOnline():screenID() != nil else{return reply(7)}
        lanClient.markSwitching(true)
        do {
            try desktopPipe.write(contentsOf:Data("\(source) \(mirror ? 0:1)\n".utf8))
            reply(0)
            publish()
        }catch{
            lanClient.markSwitching(false)
            reply(3)
        }
    }

    func startWirelessStream(_ peer:LANPeer){
        guard port>1024,active,!shuttingDown,!cleaning else{return}
        if let request=unlockAttempt,request.peer != peer || !permitUnlockAttempt(request) {cleanup();return}
        lanClient.start(peer:peer,hostPort:port,highRefresh:model.fastWifi,
                        recovering:model.wireless.step == .retrying,textInput:PadTextInput(),
                        desktop:{ [weak self] action,source,mirror,reply in
                            self?.desktopCommand(action,source,mirror,reply)
                        },resumeID:unlockAttempt?.id){ [weak self] event in
            guard let self,!shuttingDown,!cleaning,model.wireless.usingLAN || model.wireless.step == .authorizing else{return}
            if let request=unlockAttempt,!permitUnlockAttempt(request){cleanup();return}
            switch event {
            case .verified:break
            case .requestingVideo:
                if let source=wirelessUSBSource,!canUseUSBSource(source) {
                    rejectWireless("USB 连接或设备已变化，已取消切换。")
                    return
                }
                guard NativeTrial.consoleReady,CGDisplayIsAsleep(CGMainDisplayID())==0,!changingScale,!attaching,
                      link == nil || (phase == .ready && verifiedConnection && screenID() != nil) else {
                    if link != nil {rejectWireless("请解锁 Mac 后再切换。")}else{cleanup()}
                    return
                }
                if model.wireless.step == .authorizing {
                    model.wireless.step = .starting
                    model.stats=nil
                    model.trial.end("无线连接使用兼容触控。")
                    model.sound.sync(viewer:nil)
                    publish()
                }
            case .streaming:
                wirelessUSBSource=nil
                unlockAttempt=nil
                cancelRetries()
                lanRecovery.didRender(at:ProcessInfo.processInfo.systemUptime)
                model.wireless.step = .live
                model.message=nil
                model.stats=nil
                let n=port, old=link
                link=nil
                if let old {
                    // The same Android activity now owns the authenticated socket.
                    // Removing the old tunnel must never force-stop that activity.
                    usbQueue.async {retireTunnel(old,n)}
                }
                beginWatching()
            case .lockedForResume(let id):
                if model.wireless.step == .returning {
                    if wirelessEndWhileCheckingUSB != .cancelled {wirelessEndWhileCheckingUSB = .tabletLocked}
                    return
                }
                guard model.wireless.step == .live,link==nil,!attaching else{return}
                model.message=nil
                cleanup(tabletLocked:true,resume:WirelessUnlock(peer:peer,id:id))
            case .tabletLocked:
                // This is also a manual disconnect on the tablet. No wake
                // ID means never retry or reopen a pending USB handoff.
                if model.wireless.step == .returning {
                    if wirelessEndWhileCheckingUSB != .cancelled {wirelessEndWhileCheckingUSB = .tabletLocked}
                    return
                }
                model.message=nil
                cleanup(tabletLocked:true)
            case .ended(let reason,let recoverable):
                if unlockAttempt != nil {
                    // Expired or revoked request: never fall back to a normal
                    // VIDEO command or a recovery loop without the lock ID.
                    model.message=nil
                    cleanup()
                    return
                }
                if model.wireless.step == .authorizing {
                    let tip=reason.contains("钥匙串") || reason.contains("本地网络") || reason.contains("密钥") ? "" : "请让两台设备加入可互访的局域网，并在平板前台打开 MorkSidePad。"
                    rejectWireless(reason+"。"+tip)
                    return
                }
                if model.wireless.step == .returning {
                    if wirelessEndWhileCheckingUSB==nil {wirelessEndWhileCheckingUSB = .dropped}
                    return
                }
                if recoverable, [.live,.retrying,.starting].contains(model.wireless.step),
                   waitForWireless(peer) {return}
                if link != nil {
                    // The original stream may have been closed after VIDEO was accepted.
                    // Rebuild even if the old reverse entry still exists. Its relay may have timed out.
                    recoverWiredSession(reason)
                }else{
                    model.message=reason+"。请在平板打开 MorkSidePad，然后重新连接。"
                    cleanup()
                }
            }
        }
    }

    private func recoverWiredSession(_ reason:String) {
        guard let old=link else{return}
        let n=port,request=USBRequest(),queue=usbQueue
        let source=wirelessUSBSource,originalTablet=usbTablet
        usbRequest=request
        awaitingUSB=false
        lanClient.stop()
        wirelessEndWhileCheckingUSB=nil
        model.wireless.step = .returning
        attaching=true
        publish()
        usbQueue.async { [weak self] in
            // If the VIDEO request was refused, the USB stream may never
            // have stopped. Never tear down a still-rendering original viewer.
            let reuse=source.map{
                $0.matches(old,hostPort:n,tabletID:originalTablet?.transportID) &&
                    $0.rendered(until:ProcessInfo.processInfo.systemUptime+4,valid:{!request.stopped})
            } ?? false
            if !reuse {retireTunnel(old,n)}
            // Only the original physical transport may be recovered here.
            let fresh=reuse ? old:old.transportID.flatMap{ id in
                !request.stopped && usbTransportID()==id ? connectUSB(n,.touch,transportID:id):nil
            }
            var declined=false
            let ok=reuse || (fresh.map{ candidate in
                guard !request.stopped,let id=candidate.transportID,id==old.transportID,usbTransportID()==id,
                      DispatchQueue.main.sync(execute:{
                          guard let self else{return false}
                          return self.usbRequest===request && self.canFinishUSB(n) && self.link?.transportID==id
                      }) else{return false}
                // Recovery has no authority to request a change of computer.
                return startConfirmedUSB(candidate,.touch,request:request){ pending in
                    if pending,!request.stopped {declined=true;request.cancel()}
                }
            } ?? false)
            let tablet=reuse ? originalTablet:(ok && !request.stopped ? USBTablet.inspect(.touch,transportID:old.transportID):nil)
            DispatchQueue.main.async { [declined] in
                guard let self,self.usbRequest===request else{
                    if let fresh {queue.async {retireTunnel(fresh,n)}}
                    return
                }
                self.link=fresh
                self.usbRequest=nil
                self.awaitingUSB=false
                self.attaching=false
                self.resetWireless()
                if self.shuttingDown || request.stopped || self.wirelessEndWhileCheckingUSB != nil {
                    self.model.message=declined ? "平板当前选择了其他电脑，已取消恢复 USB。":nil
                    self.cleanup()
                    return
                }
                if ok,let tablet,tablet.available {
                    self.usbTablet=tablet
                    self.model.message=reason+"。已恢复 USB 连接。"
                    self.beginWatching()
                }else{
                    self.model.message=reason+"。请重新连接平板。"
                    self.cleanup()
                }
            }
        }
    }

    private func canFinishUSB(_ n:UInt16)->Bool {
        port==n && active && !shuttingDown && !cleaning && attaching && !changingScale &&
            model.wireless.step == .returning && wirelessEndWhileCheckingUSB==nil &&
            !lanClient.switching && NativeTrial.consoleReady && CGDisplayIsAsleep(CGMainDisplayID())==0
    }

    func returnToUSB(){
        guard !attaching,!cleaning,!shuttingDown,!changingScale,model.wireless.step == .live,active,link==nil else{return}
        guard let ticket=lanClient.beginWiredReturn() else{
            model.message="当前会话无法安全切回 USB。请确认平板端已更新，仍使用无线连接。"
            publish()
            return
        }
        let n=port,queue=usbQueue
        wirelessEndWhileCheckingUSB=nil
        model.message=nil
        model.wireless.step = .returning
        attaching=true
        publish()
        queue.async { [weak self] in
            let outcome=WiredReturn.execute(n,ticket,continuing:{
                DispatchQueue.main.sync {
                    guard let self else{return false}
                    let end=self.wirelessEndWhileCheckingUSB
                    return self.port==n && self.attaching && !self.shuttingDown && !self.cleaning &&
                        self.model.wireless.step == .returning && (end==nil || end == .dropped)
                }
            }){
                DispatchQueue.main.sync {self?.canFinishUSB(n)==true && self?.link==nil}
            }
            DispatchQueue.main.async {
                guard let self,self.port==n,self.attaching,self.model.wireless.step == .returning,!self.cleaning else{
                    if case .accepted(let prepared,_)=outcome {queue.async {retireTunnel(prepared,n)}}
                    return
                }
                self.attaching=false
                let end=self.wirelessEndWhileCheckingUSB
                self.wirelessEndWhileCheckingUSB=nil
                if self.shuttingDown || end == .tabletLocked || end == .cancelled {
                    if case .accepted(let prepared,_)=outcome {queue.async {retireTunnel(prepared,n)}}
                    self.model.message=nil
                    self.cleanup(tabletLocked:end == .tabletLocked)
                    return
                }
                switch outcome {
                case .accepted(let prepared,let tablet):
                    self.link=prepared
                    self.usbTablet=tablet
                    self.verifiedConnection=true
                    self.model.stats=nil
                    self.resetWireless()
                    self.beginWatching()
                case .unchanged(let reason):
                    if end == .dropped {
                        self.model.message="无线连接已断开，请检查平板和数据线。"
                        self.cleanup()
                    }else{
                        self.model.wireless.step = .live
                        self.model.message=reason+"仍在使用无线连接。"
                        self.publish()
                    }
                case .failed:
                    self.error("平板已切换，但 USB 画面未就绪","请检查数据线并重新连接。")
                }
            }
        }
    }

    func forgetWireless(){
        guard !shuttingDown,!cleaning,!attaching,model.wireless.step == .idle else{return}
        cancelUnlockWait()
        LANPeer.forget()
        model.wireless.paired=false
        model.wireless.invitation=WirelessPairDisplay()
        model.message=nil
    }
}
