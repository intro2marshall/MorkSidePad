import AppKit
import Foundation
import Combine
import CoreGraphics
import ApplicationServices
import Darwin

// The display worker listens only on loopback. Wired and authenticated LAN sessions share it.
let home = FileManager.default.homeDirectoryForCurrentUser
let initialRoot = home.appendingPathComponent("Documents/Codex/PadSide")
let logDir = home.appendingPathComponent("Library/Logs/PadSide")
let appDir = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
let adb = appDir.appendingPathComponent("adb")
let host = appDir.appendingPathComponent("padhost")
// PS22 display offset. PS23 treats this as a time reference only: its
// decoder subtracts 40 ms and applies the selected, shorter render budget.
let pacingMS = 40
struct ResultText {
    let code: Int32
    let output: String
    var ok: Bool { code == 0 }
}
func command(_ exe: URL, _ args: [String], timeout: Double = 9) -> ResultText {
    let p = Process(), pipe = Pipe(), done = DispatchSemaphore(value: 0)
    p.executableURL = exe
    p.arguments = args
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    p.terminationHandler = { _ in done.signal() }
    do { try p.run() } catch { return ResultText(code: -2, output: "") }
    if done.wait(timeout: .now() + timeout) == .timedOut {
        if p.isRunning { p.terminate() }
        return ResultText(code: -1, output: "")
    }
    let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    return ResultText(code: p.terminationStatus, output: out.trimmingCharacters(in: .whitespacesAndNewlines))
}
func usb(_ args: [String], timeout: Double = 9, transportID: UInt64? = nil) -> ResultText {
    let target = transportID.map { ["-t", String($0)] } ?? ["-d"]
    return command(adb, target + args, timeout: timeout)
}

/// Resolve the only physical USB device without logging or persisting a serial.
/// Subsequent commands target this connection, so changing cables fails closed.
func usbTransportID() -> UInt64? {
    let path=usb(["get-devpath"],timeout:3)
    guard path.ok, path.output.hasPrefix("usb:") else{return nil}
    let devices=command(adb,["devices","-l"],timeout:3)
    guard devices.ok,let id=USBTablet.transport(in:devices.output,matching:path.output) else{return nil}
    let match=usb(["get-devpath"],timeout:3,transportID:id)
    return match.ok && match.output==path.output ? id:nil
}
func isTablet(transportID:UInt64?=nil) -> Bool {
    // adb -d rejects ambiguous physical connections. Identity is checked by
    // Receiver before any viewer, tunnel, input or audio route is opened.
    let result=usb(["shell","getprop","ro.build.version.sdk"],timeout:3,transportID:transportID)
    return result.ok && (Int(result.output) ?? 0)>=31
}
func originText(_ d:CGDirectDisplayID) -> String {
    let frame=CGDisplayBounds(d), primary=CGDisplayBounds(CGMainDisplayID())
    if frame.maxX<=primary.minX+1 {return "左"}
    if frame.minX>=primary.maxX-1 {return "右"}
    if frame.maxY<=primary.minY+1 {return "上"}
    return "下"
}
func firstProcess(_ pid:Int32, _ port:UInt16) -> Bool {
    guard pid>1, port>1024, Darwin.kill(pid,0)==0 else {return false}
    let ps = command(URL(fileURLWithPath:"/bin/ps"),["-ww","-p",String(pid),"-o","command="])
    let expected = initialRoot.appendingPathComponent("build/padhost-144").path + " run --port \(port) --input --fps 144 --bitrate 115 --name Xiaomi Pad 6 Pro"
    return ps.ok && (ps.output==expected || TabletScale.allCases.contains { ps.output == expected + " " + $0.launchArgs.joined(separator:" ") })
}

func touchAllowed()->Bool {CGPreflightPostEventAccess() || AXIsProcessTrusted()}
func requestTouch() {
    guard !AXIsProcessTrusted() else {return}
    let opts=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
    _=AXIsProcessTrustedWithOptions(opts)
}


let airWakeLaunch=CommandLine.arguments.contains("--airplay-wake")
var app:NSApplication{NSApplication.shared}
#if WORKBENCH
let workbench = true
#else
let workbench = false
#endif
@_cdecl("mork_preflight")
public func preflight() -> Int32 {
// A diagnostic invocation has no reason to register with the Dock, take
// a session lock, launch a display, or display a permissions prompt.
if CommandLine.arguments.contains("--build-mode") {
    #if WORKBENCH
    print("preview")
    #elseif DEVELOPMENT
    print("development")
    #else
    print("release")
    #endif
    exit(0)
}
if CommandLine.arguments.contains("--check-wireless-helper") {
    // A liveness and signing check only. No credential lookup or networking.
    guard (try? PairClient.request(.check))==PairServiceRequest.ready else{
        print("Wireless helper verification failed");exit(2)
    }
    print("PASS Wi-Fi component identity, mutual validation and private pipes")
    exit(0)
}
if CommandLine.arguments.contains("--check-keyboard") {
    // Self-test only the packaged resources. Never bind a port, open an
    // editor, request permission or consult an existing app's selection.
    guard let lex=PadPinyin(url:PadPinyin.bundled) else {print("missing keyboard lexicon");exit(2)}
    var model=PadComposition(lexicon:lex)
    for c in "nihao" {_=model.apply(.character(String(c)))}
    guard model.layout == .split,model.choices.prefix(2).map({$0.text})==["你好","👋"],
          model.apply(.choose(0)) == .edit(.text("你好")), model.raw.isEmpty,
          lex.candidates("64426").first?.text=="你好",
          lex.candidates("wuxianfuping").first?.text=="无线副屏"
          else{print("keyboard verification failed");exit(3)}
    print("PASS bundled keyboard, split layout, full pinyin, emoji and nine-key")
    exit(0)
}
if CommandLine.arguments.contains("--check") {
    print("version=\(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?") screen=\(screenID() ?? 0) scale=\(TabletScale.saved.rawValue) touch=\(TouchOptions.load().mode.rawValue) screenCapture=\(CGPreflightScreenCaptureAccess()) postEvents=\(touchAllowed())")
    exit(0)
}
if CommandLine.arguments.contains("--check-display") {
    guard let source=DisplaySizing.referenceDisplay(),let main=CGDisplayCopyDisplayMode(source),
          let id=screenID(),let mode=CGDisplayCopyDisplayMode(id) else{print("No single extended desktop");exit(2)}
    print("referenceWidth=\(main.width) referenceMM=\(CGDisplayScreenSize(source).width) desktop=\(mode.width)x\(mode.height) backing=\(mode.pixelWidth)x\(mode.pixelHeight) hz=\(mode.refreshRate)")
    exit(0)
}

if workbench {return 1}
if airWakeLaunch {
    guard AirWakeService.canWake(AirWakeService.installed?.status,paired:LANPeer.saved != nil,
        unlocked:NativeTrial.consoleReady,otherDisplay:screenID() != nil) else{exit(0)}
}
guard Instance.enter(focusExisting:!airWakeLaunch) else {exit(0)}
return airWakeLaunch ? 2:1
}

final class Coordinator:NSObject, NSApplicationDelegate {
    var item:NSStatusItem!
    let model=PanelState()
    let tone=DisplayTone()
    var usbTablet:USBTablet?
    var viewport:PadPanel?
    var restartForRate:UInt64?
    var usbRequest:USBRequest?
    var awaitingUSB=false
    var activePanel:PadPanel? {viewport ?? (model.wireless.usingLAN ? nil:usbTablet?.panel)}
    @MainActor lazy var wakeSettings=AirWakeSettings()
    var practice:PracticeWindow?
    var currentClient:Receiver = .standard
    var firstClientFile:URL {firstFile.deletingLastPathComponent().appendingPathComponent("first-client.info")}
    var desktopPipe:FileHandle?
    var worker:Process?
    var firstPID:Int32=0
    var port:UInt16=0
    var link:USBLink?
    let lanClient=LANClient()
    var unlockWait:WirelessUnlock?
    var unlockAttempt:WirelessUnlock?
    lazy var airTouch=AirPlayTouch(self)
    let wakeLifetime=AirWakeLifetime(automatic:airWakeLaunch)
    private var airPresence:AnyCancellable?
    func userOpenedApp(){
        guard wakeLifetime.automatic else{return}
        wakeLifetime.takeOver()
        airPresence=nil
        app.setActivationPolicy(.regular)
        model.flick.start()
    }
    let usbText=PadUSBText()
    let usbQueue=DispatchQueue(label:"local.padside.usb.handoff",qos:.userInitiated)
    var pairRequest:PairRequest?
    var wirelessUSBSource:WirelessUSBSource?
    var lanRecovery=LANRecovery()
    var wifiRetry:DispatchWorkItem?
    var wifiExpiry:DispatchWorkItem?
    enum WirelessEnd {case dropped,tabletLocked,cancelled}
    var wirelessEndWhileCheckingUSB:WirelessEnd?
    var startupFile:URL {firstFile.deletingLastPathComponent().appendingPathComponent("first-link.info")}
    var viewerPort:UInt16 {link?.viewerPort ?? port}
    var inputReady:Bool {firstPID>0 || touchAllowed()}
    var firstFile:URL {home.appendingPathComponent("Library/Application Support/PadSide/first-session.info")}
    var file:URL {logDir.appendingPathComponent("session.log")}
    var shuttingDown=false
    var connected=false
    var attaching=false
    var changingScale=false
    var lastReference:PadDesktop?
    var reconcileInitialSize=false
    var observer:Timer?
    var noDisplaySince:Date?
    var began=Date()
    var verifiedConnection=false
    var hasShownStatus=false
    var cleaning=false
    var lastStats=Date.distantPast
    var phase:Phase = .offline
    var active:Bool { firstPID>1 || worker != nil }
    var listeners=[NSObjectProtocol]()

    func loadActiveSession() -> Bool {
        guard let text=try? String(contentsOf:firstFile,encoding:.utf8) else {return false}
        let parts=text.split(whereSeparator:{$0.isWhitespace})
        guard parts.count==2, let id=Int32(parts[0]),let n=UInt16(parts[1]),firstProcess(id,n) else {return false}
        port=n
        firstPID=id
        if let line=try? String(contentsOf:firstClientFile,encoding:.utf8),
           line=="\(id) \(n) \(Receiver.touch.rawValue)" {
            currentClient = .touch
        }
        if let line=try? String(contentsOf:startupFile,encoding:.utf8) {
            let info=line.split(whereSeparator:{$0.isWhitespace})
            if info.count==3,UInt16(info[0])==n,let viewer=UInt16(info[1]),viewer>1024,
               Int(info[2])==pacingMS, hasReverse(abstractPort(n),n) {
                link=USBLink(viewerPort:viewer,transport:nil,reverseName:abstractPort(n))
            }
        }
        if link==nil {link=USBLink(viewerPort:n,transport:nil,reverseName:"tcp:\(n)")}
        return true
    }

    func applicationDidFinishLaunching(_ notification:Notification) {
        model.owner=self
        #if WORKBENCH
        installStatus()
        showControls()
        if let path=ProcessInfo.processInfo.environment["MORK_TEST_OUTPUT"] {
            Task { @MainActor in
                do {
                    try await Workbench.exercise(path)
                    fflush(stdout)
                    DesktopPort.event?(3)
                } catch {
                    print("FAIL isolated desktop",error)
                    fflush(stdout)
                    exit(4)
                }
            }
        }
        #else
        // HyperOS recreates the receiver when it changes the navigation
        // overlay. Never start HID verification in that transient Activity.
        model.gestureLease.prepareForChange={ [weak self] in
            guard let self,!self.shuttingDown,!self.model.wireless.usingLAN else{return}
            self.model.trial.end("正在调整平板导航，将在画面稳定后恢复直触。")
        }
        model.gestureLease.onSettled={ [weak self] in
            guard let self,self.active,!self.shuttingDown,!self.cleaning,!self.model.wireless.usingLAN,
                  self.model.live.ready,self.wirelessUSBSource==nil,!self.model.trial.running else{return}
            self.model.trial.scheduleRestore()
        }
        if !airWakeLaunch {model.flick.start()}
        installStatus()
        listeners.append(NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self] _ in
            guard let self else{return}
            if self.unlockWait != nil && !AirDisplay.screens().isEmpty {self.cancelUnlockWait()}
            if self.retireWirelessRetryForAirPlay(){return}
            self.airTouch.sync()
        })
        let workspace=NSWorkspace.shared.notificationCenter
        listeners.append(workspace.addObserver(forName:NSWorkspace.screensDidWakeNotification,object:nil,queue:.main){ [weak self] _ in
            self?.airTouch.sync()
            guard let self,self.active,!self.shuttingDown,!self.model.wireless.usingLAN,!self.model.trial.running else{return}
            self.model.trial.scheduleRestore()
        })
        listeners.append(workspace.addObserver(forName:NSWorkspace.screensDidSleepNotification,object:nil,queue:.main){ [weak self] _ in
            self?.airTouch.stop()
            self?.cancelUSBHandoffOnLock()
            self?.model.gestureLease.sync(viewer:nil)
            self?.model.flick.sync(ready:false,changing:true)
            self?.model.sound.sync(viewer:nil)
            self?.model.trial.end("显示器已休眠，已暂停直触。")
        })
        let nc=DistributedNotificationCenter.default()
        listeners.append(nc.addObserver(forName:Instance.focus,object:nil,queue:.main){ [weak self] _ in self?.showControls() })
        listeners.append(nc.addObserver(forName:StreamStats.name,object:nil,queue:.main){ [weak self] note in
            guard let self,self.active,!self.cleaning,let data=StreamStats.read(note,pid:self.worker?.processIdentifier ?? self.firstPID) else{return}
            self.lastStats=Date()
            if data.viewport.count==3 {
                self.viewport=PadPanel(width:data.viewport[0],height:data.viewport[1],dpi:data.viewport[2])
            }
            if self.model.stats != data {self.model.stats=data}
        })
        if airWakeLaunch {
            // Never fall through to a USB scan, a wireless session or a
            // settings window, even if the screen disappeared during launch.
            airTouch.sync()
            airPresence=model.$air.map{$0 != nil}.removeDuplicates().sink{[weak self] visible in
                self?.wakeLifetime.observe(visible:visible){[weak self] in
                    guard let self,!self.shuttingDown,!self.active,self.phase == .offline,
                          !self.attaching,!self.cleaning,!self.model.wireless.busy else{return}
                    self.airTouch.sync()
                    if self.model.air==nil {self.disconnect()}
                }
            }
            return
        }
        if loadActiveSession() {
            verifiedConnection=true
            beginWatching()
        }else{
            airTouch.sync()
            if model.air==nil && !CommandLine.arguments.contains("--settings") {connect(usbOnly:CommandLine.arguments.contains("--usb-start"))}
        }
        if !CommandLine.arguments.contains("--background"){showControls()}
        #endif
    }
    func connect(usbOnly:Bool=false, resumingUSB:UInt64?=nil) {
        guard phase == .offline,!active,!attaching,!cleaning,!shuttingDown,!model.wireless.busy else{return}
        cancelUnlockWait()
        airTouch.sync()
        guard model.air==nil else{return}
        model.message=nil
        phase = .connecting
        publish()
        guard screenID()==nil else {
            error("已有副屏正在运行","请先断开原来的副屏连接。")
            return
        }
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let id=usbTransportID()
            let ok=id != nil && (resumingUSB==nil || resumingUSB==id) && isTablet(transportID:id)
            let client=ok ? Receiver.preferred(transportID:id):nil
            let tablet=client.map{USBTablet.inspect($0,transportID:id,waitForIdle:resumingUSB != nil)}
            DispatchQueue.main.async {
                guard let self,!self.shuttingDown,self.phase == .connecting else{return}
                if !AirDisplay.screens().isEmpty {
                    self.phase = .offline
                    self.publish()
                    return
                }
                if let resumingUSB, id != resumingUSB {
                    self.error("USB 连接已变化","已停止切换刷新率，请确认平板后再连接。")
                    return
                }
                if !ok && !usbOnly && LANPeer.saved != nil && screenID()==nil {
                    self.phase = .offline
                    self.connectWireless()
                    return
                }
                guard ok else { self.error("未找到平板","可在连接页添加无线设备，或用 USB 连接已开启调试的 Android 12 及以上平板。");return }
                guard let client else { self.error("未找到接收端","请检查平板上的 MorkSidePad 版本及签名。");return }
                guard screenID()==nil else {self.error("检测到另一台副屏","没有重复创建设备。");return}
                guard let tablet,tablet.available else{
                    self.error("无法确认平板状态","请确认平板已解锁，并在平板上打开 MorkSidePad 后重试。")
                    return
                }
                guard !tablet.busy else{
                    self.error("平板正在使用","请先在平板上断开当前投屏，或手动选择这台 Mac。")
                    return
                }
                self.currentClient=client
                self.usbTablet=tablet
                self.prepare()
            }
        }
    }
    func prepare() {
        if unlockAttempt != nil && !CGPreflightScreenCaptureAccess() {
            resetWireless();phase = .offline;publish();return
        }
        if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() {
            error("需要屏幕录制权限","请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中允许「MorkSidePad」。若更新后仍提示，移除旧条目并重新添加「应用程序」中的「MorkSidePad」，然后重新打开。\n\n默认采集平板扩展桌面。选择无线复制时会采集 MacBook 内建屏幕。不会采集麦克风。")
            return
        }
        // Optional pointer access is requested only from its settings button.
        do {
            try FileManager.default.createDirectory(at:logDir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try Data().write(to:file,options:.atomic)
            let handle=try FileHandle(forWritingTo:file)
            let p=Process()
            port=UInt16.random(in:35000...58999)
            p.executableURL=host
            var env=ProcessInfo.processInfo.environment
            env["PADSIDE_OWNER_PID"]=String(getpid())
            p.environment=env
            var args=["run","--port",String(port),"--input","--fps","144","--bitrate","115","--name","MorkSidePad"]
            args += TabletScale.saved.launchArgs
            p.arguments=args
            p.standardOutput=handle
            p.standardError=handle
            let pipe=Pipe()
            p.standardInput=pipe
            _ = fcntl(pipe.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
            try p.run()
            desktopPipe=pipe.fileHandleForWriting
            worker=p
            try? handle.close()
            waitForListener(p, deadline:Date().addingTimeInterval(6))
        } catch {self.error("无法启动副屏",error.localizedDescription)}
    }
    func waitForListener(_ process: Process, deadline: Date) {
        guard !shuttingDown,!cleaning,worker===process else {return}
        if let request=unlockAttempt,!permitUnlockAttempt(request){cleanup();return}
        if process.isRunning, let line=try? String(contentsOf:file,encoding:.utf8),
           line.contains("listening on 127.0.0.1:\(port)") {
            if model.wireless.step == .authorizing {
                guard let peer=LANPeer.saved else{error("未能连接","请在连接页重新配对。");return}
                startWirelessStream(peer)
            }else{attach()}
        } else if process.isRunning && Date()<deadline {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.12) { [weak self] in self?.waitForListener(process,deadline:deadline) }
        } else {
            error("无法启动副屏","本机传输服务没有就绪。请稍后重新连接。")
        }
    }
    func attach() {
        guard worker?.isRunning == true || firstPID>0 else {return}
        let n=port,client=currentClient,selectedUSB=usbTablet?.transportID
        let request=USBRequest()
        usbRequest=request
        attaching=true
        usbQueue.async { [weak self] in
            let prepared=selectedUSB.flatMap{connectUSB(n,client,transportID:$0)}
            let result=prepared.map { link in
                startConfirmedUSB(link,client,request:request) { [weak self] waiting in
                    DispatchQueue.main.async { [weak self] in
                        guard let self,self.usbRequest===request,!request.stopped else{return}
                        self.awaitingUSB=waiting
                        self.publish()
                    }
                }
            } ?? false
            DispatchQueue.main.async {
                guard let self else {return}
                self.link=prepared
                self.verifiedConnection=prepared != nil
                self.attaching=false
                self.usbRequest=nil
                self.awaitingUSB=false
                if self.shuttingDown || request.stopped {self.cleanup();return}
                guard result else { self.error("平板未确认首帧","请检查平板是否解锁。首次全屏若有系统提示，请先点「知道了」。切换电脑需要在平板上确认。");return }
                self.beginWatching()
            }
        }
    }

    func beginWatching(){
        began=Date()
        if !model.wireless.usingLAN {model.trial.scheduleRestore(fresh:true)}
        lastReference=activePanel?.current
        reconcileInitialSize = !hasShownStatus && TabletScale.saved == .match
        phase = .connecting
        noDisplaySince=nil
        observer?.invalidate()
        let timer=Timer(timeInterval:1,repeats:true){[weak self] _ in self?.check()}
        timer.tolerance=0.15
        RunLoop.main.add(timer,forMode:.common)
        observer=timer
        check()
    }
    func publish(){
        let id=phase == .ready ? screenID():nil
        var state=LiveStatus()
        state.phase=phase
        state.touchReady=inputReady
        if firstPID>0,phase == .ready {
            state.nextRecording=CGPreflightScreenCaptureAccess()
            state.nextInput=touchAllowed()
        }
        state.wireless=model.wireless.usingLAN
        state.mirrored=state.wireless && lanClient.mirrored
        state.wirelessFast=state.wireless && model.fastWifi
        state.enhanced=currentClient == .touch && !state.wireless
        state.paced=viewerPort != port && !state.wireless
        state.busy=changingScale || attaching || cleaning || (state.wireless && (model.wireless.busy || lanClient.switching))
        if state.wireless && model.wireless.sent != lanClient.frames { model.wireless.sent=lanClient.frames }
        let quality=model.wireless.step == .live ? lanClient.quality : nil
        if model.wireless.quality != quality { model.wireless.quality=quality }
        var tip="MorkSidePad · \(phase.label)"
        if let id,let mode=CGDisplayCopyDisplayMode(id){
            if let panel=activePanel {
                let reference=TabletScale.reference(on:id,mode:mode,panel:panel)
                let actual=TabletScale.current(mode,reference:reference,panel:panel)
                state.scale=actual?.rawValue ?? 0
                state.choices=TabletScale.available(id,mode,reference:reference,panel:panel).map{$0.rawValue}
                let (w,h)=panel.pixels.oriented(mode.width<mode.height)
                state.physical="\(w) × \(h)"
            }
            state.edge=originText(id)
            state.hz=Int(mode.refreshRate.rounded())
            state.points="\(mode.width) × \(mode.height)"
            state.backing="\(mode.pixelWidth) × \(mode.pixelHeight)"
            if #available(macOS 27.0,*) {
                state.nativeTouch=model.systemInput || NSScreen.screens.first(where:{ ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id })?.touchCapabilities.contains(.multiTouch) ?? false
            }
            tip="MorkSidePad · \(state.physical) · \(state.hz) Hz · \(state.scaleLabel) · 主屏\(state.edge)侧"
        }
        if state.mirrored {
            tip="MorkSidePad · 复制 MacBook 屏幕"
            let bounds=CGDisplayBounds(CGMainDisplayID())
            state.points="\(Int(bounds.width)) × \(Int(bounds.height))"
        }
        model.trial.check(state)
        if model.live != state {model.live=state}
        let interactive=state.ready && !shuttingDown && NativeTrial.consoleReady && CGDisplayIsAsleep(CGMainDisplayID())==0
        model.flick.sync(ready:interactive && !state.mirrored,changing:state.busy)
        let routeSound=interactive && !state.busy && state.enhanced && verifiedConnection && id != nil
        let wirelessSound=interactive && !state.busy && state.wireless && model.wireless.step == .live && (id != nil || state.mirrored)
        model.sound.sync(viewer:routeSound ? viewerPort:nil,wireless:wirelessSound ? lanClient.audio:nil)
        // Keep USB media working through pairing, but don't reacquire the
        // navigation overlay between its restoration and the Wi-Fi first frame.
        let lease=routeSound && !model.wireless.busy && usbTablet?.gestureEligible == true && model.options.gesturesEnabled
        model.gestureLease.sync(viewer:lease ? viewerPort:nil,transportID:link?.transportID)
        usbText.sync(viewer:routeSound && model.options.mode != .off ? viewerPort:nil)
        if state.wireless {tip += " · Wi-Fi"}
        tip += " · 右键打开全部设置"
        airTouch.sync()
        if let air=model.air {tip="MorkSidePad · AirPlay · "+air.label}
        if item?.button?.toolTip != tip {item?.button?.toolTip=tip}
        tone.apply(id:id,brightness:model.brightness,warmth:model.warmth)
    }
    func check(){
        guard !shuttingDown,!cleaning,active else{return}
        if wirelessUSBSource != nil && (!NativeTrial.consoleReady || CGDisplayIsAsleep(CGMainDisplayID()) != 0) {
            cancelUSBHandoffOnLock()
        }
        if Date().timeIntervalSince(lastStats)>5 && model.stats != nil {model.stats=nil}
        // An asleep display disappears from the active list. This is not a
        // cable pull. Keep the relay and never start touch on a locked Mac.
        if connected && CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            noDisplaySince=nil
            model.gestureLease.sync(viewer:nil)
            usbText.sync(viewer:nil)
            model.trial.end("显示器已休眠，已暂停直触。")
            model.flick.sync(ready:false,changing:true)
            model.sound.sync(viewer:nil)
            return
        }
        if model.trial.running && !NativeTrial.consoleReady {
            model.trial.end("Mac 已锁定，已暂停直触。")
            model.trial.scheduleRestore()
        }
        if model.wireless.usingLAN && (model.wireless.busy || lanClient.switching) {
            publish()
            return
        }
        if model.wireless.step == .live && lanClient.mirrored {
            // A mirror follower is online but may be absent from the active
            // desktop list. Do not run scale, placement or AX on its master.
            guard wirelessMirrorIsOnline() else{
                model.message="复制的屏幕已变化，已停止无线投屏。"
                cleanup()
                return
            }
            noDisplaySince=nil
            phase = .ready
        }else if let id=screenID(){
            noDisplaySince=nil
            if !connected,!model.wireless.usingLAN,let tablet=usbTablet,tablet.code>=300,
               let mode=CGDisplayCopyDisplayMode(id),mode.refreshRate>0,
               Int(mode.refreshRate.rounded())<tablet.selectedRate(),model.message==nil {
                model.message="平板按当前解码能力和高刷设置选择了 \(Int(mode.refreshRate.rounded())) Hz。"
            }
            connected=true
            phase = .ready
            verifiedConnection=true
            if !changingScale && Date().timeIntervalSince(began)>2,let mode=CGDisplayCopyDisplayMode(id) {
                followReference(id,mode)
            }
            if let pref=UserDefaults.standard.string(forKey:"edge"),!hasShownStatus,pref != originText(id),PanelState.edges.contains(pref){
                place(pref,save:false)
            }
            hasShownStatus=true
        }else if connected {
            if noDisplaySince==nil {noDisplaySince=Date()}
            if Date().timeIntervalSince(noDisplaySince!)>2.8 && !attaching && !model.wireless.busy {
                stopConnection()
                return
            }
            phase = .connecting
        }else if Date().timeIntervalSince(began)>17 && !attaching {
            error("未能连接","请检查屏幕录制权限、USB 数据线和平板解锁状态。")
            return
        }
        publish()
        if !model.wireless.usingLAN && wirelessUSBSource==nil && !model.gestureLease.changing {model.trial.resumeIfReady(model)}
    }
    func place(_ edge:String,save:Bool){
        guard phase == .ready,!cleaning,let id=screenID(),PanelState.edges.contains(edge) else{return}
        let r=CGDisplayBounds(CGMainDisplayID()),side=CGDisplayBounds(id)
        var proposed=CGRect(origin:r.origin,size:side.size)
        switch edge {
        case "左":proposed.origin.x=r.minX-side.width
        case "右":proposed.origin.x=r.maxX
        case "上":proposed.origin.y=r.minY-side.height
        case "下":proposed.origin.y=r.maxY
        default:return
        }
        for screen in NSScreen.screens {
            guard let i=(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value, i != id else {continue}
            if CGDisplayBounds(i).intersects(proposed) {
                if save {model.message="此处已有显示器，请在系统显示器设置中排列。"}
                return
            }
        }
        var cfg:CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else{return}
        guard CGConfigureDisplayOrigin(cfg,id,Int32(proposed.minX),Int32(proposed.minY)) == .success else {
            CGCancelDisplayConfiguration(cfg);return
        }
        let result=CGCompleteDisplayConfiguration(cfg,.forSession)
        if save && result == .success {
            model.message=nil
            UserDefaults.standard.set(edge,forKey:"edge")
        }else if save {model.message="未能更改排列，请使用系统显示器设置。"}
        publish()
    }
    @objc func openSettings(){if let url=URL(string:"x-apple.systempreferences:com.apple.Displays-Settings.extension"){NSWorkspace.shared.open(url)}}
    @objc func screenSettings(){
        if !CGPreflightScreenCaptureAccess() {_=CGRequestScreenCaptureAccess()}
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"){NSWorkspace.shared.open(url)}
    }
    @objc func touchSettings() {
        requestTouch()
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"){NSWorkspace.shared.open(url)}
    }
    @objc func showReceiver(){
        guard phase == .ready,!shuttingDown,!attaching,!cleaning,!model.wireless.busy,let link else{return}
        let address=link.viewerPort,current=currentClient,n=port
        attaching=true
        model.message=nil
        publish()
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            var used=current
            var ok=false
            if let id=link.transportID,isTablet(transportID:id),hasReverse(link.reverseName,n,transportID:id),let client=Receiver.preferred(transportID:id) {
                if client != current {
                    let canReturn=current.verified(transportID:id)
                    ok=client.start(address,restart:true,transportID:id)
                    if ok {used=client}
                    else if canReturn {ok=current.start(address,restart:false,transportID:id)}
                }else{ok=current.start(address,restart:false,transportID:id)}
            }
            let displayed=used,success=ok
            DispatchQueue.main.async {
                guard let self else{return}
                self.attaching=false
                self.currentClient=displayed
                if self.firstPID>0 {
                    try? "\(self.firstPID) \(n) \(displayed.rawValue)".write(to:self.firstClientFile,atomically:true,encoding:.utf8)
                }
                if self.shuttingDown {self.cleanup();return}
                self.publish()
                if success{self.model.trial.scheduleRestore(fresh:true)}
                if !success {self.model.message="请解锁平板并检查 USB 连接"}
            }
        }
    }

    @objc func disconnect(){DesktopPort.event?(3)}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{
        if !shuttingDown && item != nil {DispatchQueue.main.async{ [weak self] in self?.showControls() }}
        return false
    }
    func error(_ title:String,_ detail:String){
        guard !shuttingDown else{return}
        model.message=title+"。"+detail
        if active {cleanup()} else {resetWireless();phase = .offline;publish()}
    }
    func stopConnection(){
        cancelUnlockWait()
        if attaching,let request=usbRequest {request.cancel();return}
        if !cleaning,!shuttingDown,attaching,model.wireless.step == .returning {
            wirelessEndWhileCheckingUSB = .cancelled
            lanClient.stop()
            return
        }
        guard !cleaning,!shuttingDown,!attaching,active else{return}
        model.message=nil
        cleanup()
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if shuttingDown {return .terminateLater}
        if workbench {return .terminateNow}
        shuttingDown=true
        usbRequest?.cancel()
        cancelUnlockWait()
        wakeLifetime.takeOver();airPresence=nil
        airTouch.stop()
        pairRequest?.cancel()
        lanClient.stop()
        model.trial.end()
        model.sound.sync(viewer:nil)
        model.gestureLease.sync(viewer:nil)
        usbText.sync(viewer:nil)
        model.flick.stop()
        observer?.invalidate()
        tone.hide()
        if !active && !cleaning {return .terminateNow}
        if !attaching {cleanup()}
        return .terminateLater
    }
    // Dropping the USB link or turning off the switch must leave an immediately
    // usable menu item. Only explicitly quitting the app removes the icon.
    func cleanup(tabletLocked:Bool=false,resume:WirelessUnlock?=nil){
        guard !cleaning else{return}
        cleaning=true
        resetWireless()
        if tabletLocked,!shuttingDown,let resume {
            unlockWait=resume
            model.wireless.waitingForUnlock=true
        }
        model.flick.endConnection()
        // With an explicit tablet lock the wireless session is already over.
        // Publish offline now, keeping connection controls busy until teardown.
        phase = tabletLocked ? .offline:.stopping
        observer?.invalidate()
        observer=nil
        practice?.close()
        tone.hide()
        publish()
        let p=worker,id=firstPID,n=port,first=firstFile,startup=startupFile,existing=link
        let own=verifiedConnection || id>0,selection=firstClientFile
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            if let p,p.isRunning {p.terminate()}
            if id>1 {
                if firstProcess(id,n){Darwin.kill(id,SIGTERM)}
                if let text=try? String(contentsOf:first,encoding:.utf8),
                   text.trimmingCharacters(in:.whitespacesAndNewlines)=="\(id) \(n)" {
                    for url in [first,startup,selection] {try? FileManager.default.removeItem(at:url)}
                }
            }
            if own,let existing {removeReverse(existing.reverseName,n,transportID:existing.transportID)}
            if let t=existing?.transport,t.isRunning {t.terminate()}
            for _ in 0..<46 {
                if screenID()==nil && p?.isRunning != true {break}
                Thread.sleep(forTimeInterval:0.095)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else{return}
                try? self.desktopPipe?.close()
                self.desktopPipe=nil
                self.worker=nil;self.firstPID=0;self.port=0;self.link=nil
                self.verifiedConnection=false;self.connected=false;self.cleaning=false
                self.hasShownStatus=false;self.model.stats=nil;self.phase = .offline
                self.viewport=nil
                if self.shuttingDown {DesktopPort.event?(4)}
                else if let id=self.restartForRate {
                    self.restartForRate=nil
                    self.connect(usbOnly:true,resumingUSB:id)
                }
                else{self.publish();self.listenForUnlock()}
            }
        }
    }
}
let coordinator=Coordinator()
