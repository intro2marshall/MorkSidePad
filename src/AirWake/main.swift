import AppKit
import Darwin

private let identifier="local.padside.xiaomi6pro"

// Resolve our own signed parent, including when the app was relocated.
// Do not search Launch Services for another installation with the same ID.
private func parentApplication()->URL? {
    var length:UInt32=0
    guard _NSGetExecutablePath(nil,&length) != 0,length>0 else{return nil}
    var path=[CChar](repeating:0,count:Int(length))
    guard _NSGetExecutablePath(&path,&length)==0 else{return nil}
    let helper=URL(fileURLWithPath:String(cString:path)).resolvingSymlinksInPath()
    let app=helper.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard app.pathExtension=="app",helper.path==app.appendingPathComponent("Contents/Helpers/PadAirWake").path,
          let bundle=Bundle(url:app),bundle.bundleIdentifier==identifier,
          bundle.executableURL?.resolvingSymlinksInPath().path==app.appendingPathComponent("Contents/MacOS/MorkSidePad").path
    else{return nil}
    return app
}

private final class Observer:NSObject,NSApplicationDelegate {
    private let parent:URL
    private var gate=WakeGate()
    private var pending:DispatchWorkItem?
    private var sleeping=false
    private var opening=false

    init(_ parent:URL){self.parent=parent}

    func applicationDidFinishLaunching(_ notification:Notification) {
        let workspace=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self,selector:#selector(suspend),name:name,object:nil)
        }
        for name in [NSWorkspace.didWakeNotification,NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self,selector:#selector(resume),name:name,object:nil)
        }
        let distributed=DistributedNotificationCenter.default()
        distributed.addObserver(self,selector:#selector(suspend),name:.init("com.apple.screenIsLocked"),object:nil)
        distributed.addObserver(self,selector:#selector(resume),name:.init("com.apple.screenIsUnlocked"),object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(changed),
          name:NSApplication.didChangeScreenParametersNotification,object:nil)
        // Keep the explicit removal event even across rapid reconnects.
        CGDisplayRegisterReconfigurationCallback({id,flags,context in
            guard let context,!flags.contains(.beginConfigurationFlag) else{return}
            let observer=Unmanaged<Observer>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                if flags.contains(.removeFlag){observer.gate.removed(id)}
                observer.schedule()
            }
        },Unmanaged.passUnretained(self).toOpaque())
        schedule()
    }

    @objc private func suspend(_ note:Notification){
        sleeping=true
        pending?.cancel();pending=nil
        gate.suspended()
    }
    @objc private func resume(_ note:Notification){
        sleeping=false
        schedule()
    }
    @objc private func changed(_ note:Notification){schedule()}

    private var unlocked:Bool {
        !sleeping && CGDisplayIsAsleep(CGMainDisplayID())==0 &&
            WakeGate.unlocked(CGSessionCopyCurrentDictionary() as? [String:Any],uid:getuid())
    }
    private var running:Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier:identifier)
            .contains{!$0.isTerminated && $0.processIdentifier != getpid()}
    }
    // Coalesce notification bursts. Each burst gets a finite number of
    // settle attempts for localized names, rotation and mode negotiation.
    private func schedule(_ attempt:Int=0){
        pending?.cancel();pending=nil
        guard !sleeping,!opening,attempt<WakeGate.delays.count else{return}
        let job=DispatchWorkItem{[weak self] in self?.inspect(attempt)}
        pending=job
        DispatchQueue.main.asyncAfter(deadline:.now()+WakeGate.delays[attempt],execute:job)
    }
    private func inspect(_ attempt:Int) {
        pending=nil
        let active=unlocked
        let screens=active ? AirDisplay.screens():[]
        let target=AirDisplay.current(screens).map{WakeGate.Target(id:$0.id,uuid:$0.uuid)}
        let screen=target.map(WakeGate.Screen.ready) ?? (screens.isEmpty ? .absent:.changing)
        let decision=gate.evaluate(screen,sessionReady:active,otherDisplay:active && screenID() != nil,
            running:active && running,now:ProcessInfo.processInfo.systemUptime)
        switch decision {
        case .idle:return
        case .recheck:schedule(attempt+1)
        case .launch(let expected):
            guard !running else{return}
            guard unlocked,screenID()==nil,let display=AirDisplay.current(),
                  display.id==expected.id,display.uuid==expected.uuid else{
                gate.failed(expected);schedule(attempt+1);return
            }
            let config=NSWorkspace.OpenConfiguration()
            config.arguments=["--airplay-wake"]
            config.activates=false
            config.promptsUserIfNeeded=false
            config.addsToRecentItems=false
            config.allowsRunningApplicationSubstitution=false
            opening=true
            NSWorkspace.shared.openApplication(at:parent,configuration:config){[weak self] app,error in
                DispatchQueue.main.async {
                    guard let self else{return}
                    self.opening=false
                    if error != nil || app==nil {
                        self.gate.failed(expected)
                        self.schedule(attempt+1)
                    }else{self.schedule()}
                }
            }
        }
    }
}

guard #available(macOS 27.0,*),let parent=parentApplication() else{exit(0)}
private let observer=Observer(parent)
let app=NSApplication.shared
guard app.setActivationPolicy(.prohibited) else{exit(0)}
app.delegate=observer
app.run()
