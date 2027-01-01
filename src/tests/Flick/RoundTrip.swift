import Cocoa

struct Failure: LocalizedError { let errorDescription: String?; init(_ message: String) { errorDescription = message } }

@main
struct RoundTrip {
    static func check(_ ok: Bool, _ message: String) throws {
        if !ok { throw Failure(message) }
    }

    static func main() {
        do { try exercise() }
        catch { print("FAIL:",error.localizedDescription); exit(1) }
    }
    static func exercise() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        guard AXIsProcessTrusted(), let layout = PadScreens.current(), let side = layout.side
        else { throw Failure("需要已授权的测试宿主和左右排列的 PadSide。") }
        print("Connected: \(side.rawValue), Spaces conflict = \(SpacesGuard.mayConflict())")
        let focused=CommandLine.arguments.contains("--focus")
        let front=NSWorkspace.shared.frontmostApplication
        let fixture = Process()
        fixture.executableURL = URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("Fixture")
        let input = Pipe(), output = Pipe()
        fixture.standardInput = input
        fixture.standardOutput = output
        try fixture.run()
        defer {
            if focused,NSWorkspace.shared.frontmostApplication?.processIdentifier==fixture.processIdentifier {
                front?.activate(options:[])
            }
            try? input.fileHandleForWriting.close()
            fixture.waitUntilExit()
        }
        let ready = String(decoding: output.fileHandleForReading.availableData,as:UTF8.self)
        try check(ready.hasPrefix("READY "), "Fixture did not start")
        let pid = fixture.processIdentifier
        try check(pid > 0 && fixture.isRunning, "no fixture pid")
        func frames() -> [WindowKey:CGRect] {
            Dictionary(uniqueKeysWithValues:VisibleWindow.list(restrictTo:pid).map { ($0.key,$0.frame) })
        }
        let before = frames()
        let primary = before.filter { layout.owner(of:$0.value) == layout.main.id }
        let secondary = before.filter { layout.owner(of:$0.value) == layout.pad.id }
        print("fixture before: \(primary.count) main, \(secondary.count) pad")
        try check(primary.count == 2 && secondary.count == 1 && before.count == 3 &&
                  before.keys.allSatisfy { $0.pid == pid }, "fixture window count or PID")
        let transfer = Transfer(restrictTo:pid)
        let left = side == .left
        func simulated(_ isLeft: Bool) throws -> MoveAction {
            var detector = SwipeDetector()
            func hand(_ x:Double) -> [SwipeDetector.Contact] {
                (0..<4).map { .init(id:Int32($0),x:x+Double($0)*0.10,y:0.5) }
            }
            _ = detector.update(hand(0.35),at:0)
            guard let detected = detector.update(hand(isLeft ? 0.18 : 0.52),at:0.14),
                  let action = layout.action(isLeft:detected) else { throw Failure("Detector did not dispatch") }
            return action
        }
        let recall = try simulated(!left)
        let send = try simulated(left)
        func run(_ action:MoveAction, _ scope:Scope = .all) -> Outcome {
            let r = transfer.perform(action,scope:scope,frontPID:pid,layout:layout)
            print(r.message)
            Thread.sleep(forTimeInterval:0.16)
            return r
        }
        let original = secondary.first!
        func allOn(_ display: Display, _ items: [WindowKey:CGRect]) -> Bool {
            items.keys == before.keys && items.values.allSatisfy { layout.owner(of: $0) == display.id }
        }
        func focus(pad: Bool) throws {
            let line = pad ? "focusPad" : "focus"
            try input.fileHandleForWriting.write(contentsOf:Data((line + "\n").utf8))
            for _ in 0..<30 {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                   let window = WindowAX.value(WindowAX.app(pid), kAXFocusedWindowAttribute),
                   CFGetTypeID(window) == AXUIElementGetTypeID(),
                   let id = WindowAX.number(window as! AXUIElement), (id == original.key.number) == pad { return }
            }
            throw Failure("Fixture window did not gain focus")
        }
        // No history. Recall must include a window that started on the Pad.
        let first = run(recall)
        let together = frames()
        try check(first.moved == 1 && allOn(layout.main, together) &&
                  primary.allSatisfy { together[$0.key] == $0.value }, "Untracked Pad window not collected")
        try check(run(recall).moved == 0 && frames() == together, "Repeated recall")
        print("PASS cold recall of original Pad window, two main windows untouched")

        // Simulate dragging only that window to the Pad without going through Transfer.
        guard let windows = WindowAX.value(WindowAX.app(pid), kAXWindowsAttribute) as? [AXUIElement],
              let w = windows.first(where: { WindowAX.number($0) == original.key.number }),
              let frame = WindowAX.rect(w),
              WindowAX.move(w,from:frame,to:original.value,layout:layout,
                            destination:layout.pad,resizable:true) != nil else { throw Failure("Manual move") }
        Thread.sleep(forTimeInterval:0.16)
        try check(frames() == before, "Original fixture layout could not be reset")
        let sent = run(send)
        let after = frames()
        try check(sent.moved == 2 && allOn(layout.pad, after) &&
                  after[original.key] == original.value, "Send disturbed destination")
        try check(run(send).moved == 0 && frames() == after, "Duplicate send")
        let none = transfer.perform(recall,scope:.current,frontPID:nil,layout:layout)
        try check(none.moved == 0 && frames() == after, "Moved an unrelated window without focus")
        try check(run(recall).moved == 3 && frames() == together, "Mixed recall did not restore all windows")
        try check(run(send).moved == 3 && frames() == after, "Pad placement not restored")
        try check(run(recall).moved == 3 && frames() == together, "Main placements not restored")
        print("PASS mixed recall, manual drag, no accidental fallback, exact geometry on both displays")

        for (a, b, expected) in [(send, recall, together), (recall, send, after)] {
            if a == recall { try check(run(send).moved == 3, "Reverse setup") }
            let out = transfer.perform(a,scope:.all,frontPID:pid,layout:layout)
            let back = transfer.perform(b,scope:.all,frontPID:pid,layout:layout)
            try check(out.moved == 3 && back.moved == 3, "Immediate reversal lost a window")
            Thread.sleep(forTimeInterval:0.4)
            try check(frames() == expected, "Immediate reversal changed original frames")
        }
        print("PASS immediate reversals from both screens")
        if focused {
            try focus(pad:true)
            transfer.clear()
            try check(run(recall,.current).moved == 1, "Current original Pad window not moved")
            let mixed = frames()
            try check(mixed[original.key] == together[original.key] &&
                      primary.keys.allSatisfy { mixed[$0] == after[$0] }, "Unrelated windows moved")
            try check(run(recall,.current).moved == 0 && frames() == mixed, "Wrong-side focus fallback")
            try check(run(send,.current).moved == 1 && frames() == after, "Focused Pad window did not return")
            let returned = run(recall)
            let fresh = frames()
            // After clear() there is no saved Mac frame. Compute every new
            // destination from its Pad position, including point rounding.
            let projected = after.mapValues {
                Layout.map($0,from:layout.pad.usable,to:layout.main.usable,resizable:true)
            }
            try check(returned.moved == 3 && allOn(layout.main,fresh) && fresh == projected,
                      "Current to all after session reset")
            try focus(pad:false)
            try check(run(send,.current).moved == 1, "Focused main window not moved")
            let partial = frames()
            try check(primary.keys.filter { partial[$0] == after[$0] }.count == 1 &&
                      partial.filter { fresh[$0.key] == $0.value }.count == 2 &&
                      run(recall,.current).moved == 1 && frames() == fresh, "Focused round trip")
            print("PASS only focused window from either side, including empty history, other windows unchanged")
        }
    }
}
