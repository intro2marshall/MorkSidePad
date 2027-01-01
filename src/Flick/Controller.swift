import AppKit
import Combine
import ApplicationServices

private final class TabletMoveTicket {
    private let lock = NSLock()
    private var stopped = false
    var active:Bool { lock.lock();defer{lock.unlock()};return !stopped }
    func cancel(){lock.lock();stopped=true;lock.unlock()}
}

final class FlickController: ObservableObject {
    @Published private(set) var route: Layout?
    @Published private(set) var granted = false
    @Published private(set) var enabled = (UserDefaults.standard.object(forKey: "swipe.enabled") as? Bool) ?? true
    @Published var scope = Scope.load(from: .standard) {
        didSet { scope.save(to: .standard) }
    }
    @Published private(set) var testing = false
    @Published private(set) var conflict = false
    @Published private(set) var busy = false
    @Published private(set) var lastMove: MoveAction?
    @Published private(set) var feedback = ""
    @Published private(set) var sensorError: String?
    @Published private(set) var listening = false
    private let transfer = Transfer()
    private let builtInTransfer = Transfer()
    private var tabletTicket:TabletMoveTicket?
    private let worker = DispatchQueue(label:"local.padside.flick.transfer",qos:.userInitiated)
    private var ready = false
    @Published private(set) var changing = false
    private var started = false
    private var lastApp: NSRunningApplication?
    private var queued: (Bool, Scope, pid_t?)?
    private var generation = 0
    private var batch = WindowBatch()
    private lazy var sensor = GestureSource { [weak self] left in self?.swiped(left) }

    var side: Side? { route?.side }
    var armed: Bool { started && ready && !changing && enabled && granted && listening && !conflict && !testing && side != nil }
    var manual: Bool { started && ready && !changing && granted && side != nil && !busy && !testing }

    func start() {
        guard !started else { return }
        started = true
        let workspace = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didWakeNotification,NSWorkspace.activeSpaceDidChangeNotification] {
            workspace.addObserver(self,selector:#selector(reload), name:n,object:nil)
        }
        workspace.addObserver(self,selector:#selector(activated(_:)),name:NSWorkspace.didActivateApplicationNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(reload),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
        remember(NSWorkspace.shared.frontmostApplication)
        refresh()
    }

    // Reuse the live connection state and timer owned by the PadSide controller.
    func sync(ready: Bool, changing: Bool) {
        guard started else { return }
        self.ready = ready
        if self.changing != changing { self.changing = changing }
        if !ready || changing {
            tabletTicket?.cancel()
            queued = nil
            if testing { testing = false }
        }
        refresh()
    }

    func endConnection() {
        tabletTicket?.cancel()
        if batch.resetNeeded(nil,ended:true) { discardBatch() }
        queued=nil
    }

    private func discardBatch() {
        tabletTicket?.cancel()
        generation &+= 1
        lastMove = nil
        worker.async { [transfer,builtInTransfer] in transfer.clear();builtInTransfer.clear() }
    }

    func stop() {
        endConnection()
        started = false
        ready = false
        queued = nil
        listening = false
        sensor.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func activated(_ note: Notification) {
        remember(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }

    private func remember(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != getpid(), app.activationPolicy == .regular { lastApp = app }
    }

    @objc private func reload() {
        tabletTicket?.cancel()
        sensor.stop()
        listening = false
        sensorError = nil
        queued = nil
        refresh()
    }

    func refresh() {
        guard started else { return }
        let new = ready ? PadScreens.current() : nil
        let ok = AXIsProcessTrusted()
        let blocked = enabled && ok && new?.side != nil && SpacesGuard.mayConflict()
        if route != new {
            if batch.resetNeeded(new) { discardBatch() }
            route = new
            feedback = ""
            queued = nil
            sensorError = nil
        }
        if granted != ok { granted = ok; feedback = "" }
        if conflict != blocked { conflict = blocked; feedback = "" }
        let want = ready && !changing && (testing || (enabled && granted && side != nil && !conflict))
        if want && !listening && sensorError == nil {
            sensorError = sensor.start()
            listening = sensorError == nil
        } else if !want && listening {
            sensor.stop()
            listening = false
        }
    }

    func enable(_ value: Bool) {
        enabled = value
        if !value { queued = nil }
        testing = false
        feedback = ""
        sensorError = nil
        UserDefaults.standard.set(value,forKey:"swipe.enabled")
        refresh()
    }

    func endTest() {
        if testing { test() }
    }

    func test() {
        // Do not deliver a queued or partial trial swipe to real windows.
        sensor.stop()
        tabletTicket?.cancel()
        listening=false
        testing.toggle()
        queued = nil
        feedback = ""
        sensorError = nil
        refresh()
    }

    func authorize() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options),
           let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refresh()
    }

    func trackpadSettings() {
        if let url = URL(string:"x-apple.systempreferences:com.apple.Trackpad-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    private func swiped(_ left: Bool) {
        refresh()
        if testing {
            feedback = left ? "←  已识别四指左滑" : "已识别四指右滑  →"
            return
        }
        guard armed, let action = route?.action(isLeft:left) else { return }
        let pid = front()
        if busy {
            if tabletTicket == nil { queued = (left,scope,pid) }
            return
        }
        perform(action,scope:scope,pid:pid)
    }

    private func front() -> pid_t? {
        remember(NSWorkspace.shared.frontmostApplication)
        guard let app = lastApp, !app.isTerminated else { return nil }
        return app.processIdentifier
    }

    func manualMove(_ action: MoveAction) {
        refresh()
        perform(action,scope:scope,pid:front())
    }

    // Five-finger commands are explicit all-window moves. Never toggle
    // trackpad preferences or queue this command behind a previous gesture.
    func tabletMove(toPad:Bool, completion:@escaping (UInt8)->Void) {
        precondition(Thread.isMainThread)
        guard tabletTicket==nil,!busy,!testing,!changing else{return completion(6)}
        guard started,ready,let layout=PadScreens.tablet() else{return completion(7)}
        let primary=CGMainDisplayID()
        guard PadScreens.tabletReady(layout,primary:primary) else{return completion(7)}
        guard AXIsProcessTrusted() else{return completion(5)}
        let ticket=TabletMoveTicket()
        tabletTicket=ticket
        queued=nil
        busy=true
        let action:MoveAction=toPad ? .send:.recall
        // Sharing the ordinary history preserves round trips even when the
        // return gesture comes from a different input device.
        let engine=layout.main.id==primary ? transfer:builtInTransfer
        worker.async { [weak self] in
            let result=engine.perform(action,scope:.all,frontPID:nil,layout:layout,whileAllowed:{
                guard ticket.active else{return false}
                guard PadScreens.tabletReady(layout,primary:primary),AXIsProcessTrusted() else{
                    ticket.cancel();return false
                }
                return ticket.active
            })
            DispatchQueue.main.async {
                let valid=ticket.active && self?.tabletTicket === ticket &&
                    PadScreens.tabletReady(layout,primary:primary)
                if let self,self.tabletTicket === ticket {
                    self.tabletTicket=nil
                    self.busy=false
                }
                completion(result.tabletCode(current:valid,authorized:AXIsProcessTrusted()))
            }
        }
    }

    private func perform(_ action: MoveAction,scope: Scope,pid: pid_t?) {
        guard manual,let layout = route else { return }
        busy = true
        let epoch = generation
        feedback = action == .send ? "正在移到副屏…" : "正在取回窗口…"
        worker.async { [weak self,transfer] in
            let result = transfer.perform(action,scope:scope,frontPID:pid,layout:layout)
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.refresh()
                guard self.started, epoch == self.generation else { return }
                self.feedback = result.message
                if result.moved > 0 { self.lastMove = action }
                if let (left,mode,owner) = self.queued {
                    self.queued = nil
                    if self.armed, let next = self.route?.action(isLeft:left), next != action {
                        self.perform(next,scope:mode,pid:owner)
                    }
                }
            }
        }
    }
}
