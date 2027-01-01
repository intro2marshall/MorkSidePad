import AppKit
import Combine

final class AudioRouter:ObservableObject {
    private static let pref="sound.followPad"
    @Published private(set) var enabled=UserDefaults.standard.bool(forKey:pref)
    @Published private(set) var status="声音留在 Mac"
    @Published private(set) var playing=false
    @Published private(set) var issue:AudioIssue?
    private let worker=DispatchQueue(label:"local.padside.audio.send",qos:.userInitiated)
    private let scan=DispatchQueue(label:"local.padside.audio.focus",qos:.userInitiated)
    private var viewer:UInt16?
    private var wireless:LANAudioChannel?
    private var timer:Timer?
    private var fastScan=false
    private var clickMonitor:Any?
    private var activation:NSObjectProtocol?
    private var desktop:UInt32?
    private var revision:UInt64=0
    private var checking=false
    private var job:AudioSession?
    private var candidate:String?
    private var focusSequence:UInt64=0
    private var stableAfter:TimeInterval=0
    private var nextOutputSample:TimeInterval=0
    private var recovery=AudioRecovery()
    private var retryAfter:TimeInterval=0
    private var supported:Bool {if #available(macOS 14.2,*){return true};return false}
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}

    func set(_ value:Bool) {
        guard enabled != value else{return}
        enabled=value
        UserDefaults.standard.set(value,forKey:Self.pref)
        update()
    }
    func sync(viewer:UInt16?,wireless:LANAudioChannel?=nil) {
        guard viewer != self.viewer || wireless !== self.wireless else{return}
        self.viewer=viewer;self.wireless=wireless
        update()
    }
    func retry(){update()}
    private func polling(active:Bool) {
        guard timer==nil || fastScan != active else{return}
        timer?.invalidate()
        fastScan=active
        let t=Timer(timeInterval:active ? 0.04:0.105,repeats:true){[weak self] _ in self?.tick()}
        t.tolerance=active ? 0.004:0.012
        RunLoop.main.add(t,forMode:.common)
        timer=t
    }
    private func clear() {
        if timer != nil {polling(active:false)}
        job?.cancel();job=nil
        if playing {playing=false}
        if issue != nil {issue=nil}
        candidate=nil;stableAfter=0;recovery.reset();retryAfter=0
    }
    private func update() {
        revision &+= 1;focusSequence &+= 1
        timer?.invalidate();timer=nil
        if let clickMonitor {NSEvent.removeMonitor(clickMonitor);self.clickMonitor=nil}
        if let activation {NSWorkspace.shared.notificationCenter.removeObserver(activation);self.activation=nil}
        desktop=nil;checking=false
        clear()
        guard enabled else{status="声音留在 Mac";return}
        guard supported else{status="需要 macOS 14.2 或更高版本";return}
        guard viewer != nil || wireless != nil else{status="等待副屏连接";return}
        // A bare Finder desktop has no focused AX window. Remember the display
        // of a click only, never track the pointer or keep coordinates.
        clickMonitor=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown]){[weak self] event in
            guard let self,let point=event.cgEvent?.location,let layout=PadScreens.current() else{return}
            desktop=layout.pad.bounds.contains(point) ? layout.pad.id:layout.main.id
            focusChanged()
        }
        activation=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,
            object:nil,queue:.main){[weak self] _ in self?.focusChanged()}
        polling(active:false)
        tick()
    }
    // AX focus may lag a click by one or two compositor frames. Re-read
    // the real focused window, never guess from mere pointer movement.
    private func focusChanged(){
        focusSequence &+= 1
        let n=focusSequence
        tick()
        for ms in [12,34,70] {
            DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(ms)){[weak self] in
                guard let self,focusSequence==n else{return}
                tick()
            }
        }
    }
    private func local(_ message:String){
        if job != nil || issue != nil || candidate != nil {clear()}
        if status != message {status=message}
    }
    private func tick() {
        guard !checking else{return}
        guard enabled,viewer != nil || wireless != nil,CGDisplayIsAsleep(CGMainDisplayID())==0,
              NativeTrial.consoleReady,let layout=PadScreens.current(),
              let app=NSWorkspace.shared.frontmostApplication else{return local("声音留在 Mac")}
        if let wireless,!wireless.supported {return local("等待平板确认无线声音")}
        let pid=app.processIdentifier
        var own:CGRect?
        if pid==getpid(),let w=NSApp.keyWindow {
            var rect=w.frame;rect.origin.y=CGDisplayBounds(layout.main.id).height-rect.maxY;own=rect
        }
        let fallback=app.bundleIdentifier=="com.apple.finder" ? desktop:nil
        let saved=revision,started=now
        // During playback the speaker and focused window are checked on
        // every pass. Enumerating all output processes can run more slowly.
        let sampleOutput=job==nil || !playing || started>=nextOutputSample
        if sampleOutput {nextOutputSample=started+0.105}
        let controllerFrame=own
        checking=true
        scan.async{[weak self] in
            let rect=pid==getpid() ? controllerFrame:PlaybackScan.focusedFrame(pid)
            let pad=AudioFocus.onPad(layout,window:rect,desktop:fallback)
            let uid=pad ? PlaybackScan.speakerUID:nil
            let active=uid != nil && (!sampleOutput || PlaybackScan.hasOutput())
            DispatchQueue.main.async{[weak self] in
                guard let self,saved==revision else{return}
                checking=false
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier==pid,now-started<0.5 else{
                    tick();return
                }
                guard pad else{return local("当前焦点在 Mac · Mac 播放")}
                guard let uid else{return local("保留静音或外接音频设置")}
                guard active else{return local("当前焦点在平板 · 等待播放")}
                route(uid)
            }
        }
    }
    private func route(_ uid:String) {
        if candidate != uid {
            clear();candidate=uid;status="正在确认平板焦点…"
            stableAfter=now+0.016
            let current=revision
            DispatchQueue.main.asyncAfter(deadline:.now()+0.020){[weak self] in
                guard let self,current==revision,candidate==uid else{return}
                tick()
            }
            return
        }
        guard now>=stableAfter else{return}
        if let job {job.renew();return}
        guard retryAfter>=0,now>=retryAfter else{return}
        issue=nil;retryAfter=0
        let session=AudioSession(speaker:uid,viewer:viewer ?? 0,wireless:wireless)
        job=session
        status="正在确认平板扬声器…"
        worker.async { [weak self] in
            do {
                try session.run(onWaiting:{
                    DispatchQueue.main.async { [weak self] in
                        guard let self,self.job === session,session.valid(),!self.playing else{return}
                        self.status="当前焦点在平板 · 等待播放"
                    }
                }) {
                    DispatchQueue.main.async { [weak self] in
                        guard let self,self.job === session,session.valid() else{return}
                        self.playing=true;self.recovery.reset();self.polling(active:true)
                        self.status=session.wireless==nil ? "平板播放 · USB":"平板播放 · Wi-Fi"
                    }
                }
            } catch {
                let issue=(error as? AudioIssue) ?? .output
                DispatchQueue.main.async { [weak self] in self?.ended(session,issue) }
                return
            }
            DispatchQueue.main.async { [weak self] in self?.ended(session,.unavailable) }
        }
    }
    private func ended(_ session:AudioSession,_ reason:AudioIssue) {
        guard job === session else{return}
        job=nil;playing=false;polling(active:false)
        status="声音已回到 Mac"
        issue=reason
        if reason == .authorization {retryAfter = -1;return}
        let event:AudioRecovery.Event
        switch reason {
        case .silence:event = .silence
        case .unavailable:event = .audioChange
        default:event = .receiver
        }
        let delay=recovery.delay(after:event)
        if event == .silence {
            status="当前焦点在平板 · 等待播放";issue=nil
        }else if event == .audioChange && recovery.failures<=2 {
            status="正在重新确认平板声音…";issue=nil
        }
        let due=now+delay,version=revision
        retryAfter=due
        // Short retries should not have to wait for a second 105 ms poll.
        // Recheck the actual current display and source before opening again.
        if delay<0.105 {
            DispatchQueue.main.asyncAfter(deadline:.now()+delay){[weak self] in
                guard let self,revision==version,retryAfter==due,job==nil else{return}
                tick()
            }
        }
    }
}
