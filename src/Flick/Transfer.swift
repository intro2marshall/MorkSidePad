import Cocoa

// AX can finish the move before WindowServer updates its on-screen list.
// A reverse swipe may already be queued when the last window is sent.
struct SentPlacement {
    let frame: CGRect
    let sentAt: TimeInterval

    func settling(visible: CGRect?, at now: TimeInterval) -> Bool {
        guard now < sentAt + 0.36 else { return false }
        guard let visible else { return true }
        return !WindowAX.close(visible, frame, tolerance: 1.5)
    }

    static func leftDisplay(_ id: UInt32, layout: Layout, visible: CGRect, current: @autoclosure () -> CGRect?) -> Bool {
        guard let owner = layout.owner(of: visible), owner != id,
              let current = current() else { return false }
        return layout.owner(of: current) == owner
    }
}

struct Outcome {
    let action: MoveAction
    let scope: Scope
    var moved = 0
    var skipped = 0
    var adjusted = 0
    func tabletCode(current:Bool,authorized:Bool)->UInt8 {
        if moved>0 {return current && authorized && skipped==0 && adjusted==0 ? 1:8}
        if !authorized {return 5}
        if !current {return 7}
        return skipped==0 ? 2:3
    }
    var message: String {
        if moved == 0 {
            if skipped > 0 { return "有 \(skipped) 个窗口暂时无法移动" }
            let source = action == .send ? "主屏" : "副屏"
            if scope == .current { return "请先选中\(source)上的普通窗口" }
            return "\(source)当前桌面没有可移动的窗口"
        }
        let verb = action == .send ? "已送出" : "已取回"
        var s = "\(verb) \(moved) 个窗口"
        if skipped > 0 { s += " · 跳过 \(skipped) 个" }
        if adjusted > 0 { s += " · \(adjusted) 个位置或大小受限" }
        return s
    }
}

// Run on a single serial worker. Keep AX handles in memory only for this
// session; never search by application name, document name, or a loose PID.
final class Transfer {
    private struct Entry {
        let key: WindowKey
        let window: AXUIElement
        let original: SavedPlacement
        let sent: SentPlacement
        let destinationID: UInt32
    }
    private var history: [Entry] = []
    private var pair: [UInt32] = []
    private let restrictTo: pid_t?
    init(restrictTo pid: pid_t? = nil) { restrictTo = pid }

    func clear() { history.removeAll(); pair = [] }

    private func valid(_ layout: Layout, whileAllowed:(()->Bool)?) -> Bool {
        (whileAllowed?() ?? (CGMainDisplayID() == layout.main.id)) &&
        CGDisplayIsActive(layout.pad.id) != 0 &&
        CGDisplayIsInMirrorSet(layout.pad.id) == 0 &&
        CGDisplayBounds(layout.main.id) == layout.main.bounds &&
        CGDisplayBounds(layout.pad.id) == layout.pad.bounds
    }

    private func candidates(_ visible: [VisibleWindow], layout: Layout, sourceID: UInt32,
                            scope: Scope, frontPID: pid_t?, whileAllowed:(()->Bool)?,
                            skipped:inout Int) -> [(VisibleWindow, AXUIElement)] {
        let source = visible.filter { layout.owner(of: $0.frame) == sourceID }
        let groups = Dictionary(grouping: source, by: { $0.key.pid })
        var matched: [WindowKey: AXUIElement] = [:]
        for (pid, _) in groups {
            if whileAllowed?()==false {break}
            if scope == .current && pid != frontPID { continue }
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isHidden,
                  !app.isTerminated, app.activationPolicy == .regular || restrictTo != nil else { continue }
            let ax = WindowAX.app(pid)
            let windows: [AXUIElement]
            if scope == .current {
                guard let focused = WindowAX.value(ax,kAXFocusedWindowAttribute),
                      CFGetTypeID(focused) == AXUIElementGetTypeID() else { continue }
                windows = [focused as! AXUIElement]
            } else {
                guard let all=WindowAX.value(ax,kAXWindowsAttribute) as? [AXUIElement] else{
                    if whileAllowed != nil {skipped+=1}
                    continue
                }
                windows=all
            }
            let sameApp = visible.filter { $0.key.pid == pid }
            var ambiguous = Set<WindowKey>()
            for w in windows {
                if whileAllowed?()==false {break}
                AXUIElementSetMessagingTimeout(w,0.25)
                guard let item = WindowAX.matches(w,in:sameApp),
                      layout.owner(of: item.frame) == sourceID else { continue }
                if matched[item.key] != nil { ambiguous.insert(item.key) }
                matched[item.key] = w
            }
            for key in ambiguous { matched.removeValue(forKey: key) }
            if whileAllowed != nil {skipped+=ambiguous.count}
        }
        // Work from back to front without bringing another app to the foreground.
        return source.reversed().compactMap { item in matched[item.key].map { (item, $0) } }
    }

    func perform(_ action: MoveAction, scope: Scope, frontPID: pid_t?, layout: Layout,
                 whileAllowed:(()->Bool)?=nil) -> Outcome {
        var result = Outcome(action: action, scope: scope)
        guard AXIsProcessTrusted(), valid(layout,whileAllowed:whileAllowed) else {
            result.skipped = 1
            return result
        }
        let now = [layout.main.id,layout.pad.id]
        if pair != now { clear(); pair = now }
        let source = action == .send ? layout.main : layout.pad
        let destination = action == .send ? layout.pad : layout.main
        var visible: [VisibleWindow]
        var indexed: [WindowKey: VisibleWindow]
        // Wait only for recent sends that are still in flight. Poll the whole
        // batch together so the time limit never multiplies by window count.
        while true {
            if whileAllowed?()==false {result.skipped+=1;return result}
            visible = VisibleWindow.list(restrictTo: restrictTo)
            indexed = Dictionary(visible.map { ($0.key,$0) }, uniquingKeysWith: { a,_ in a })
            let time = ProcessInfo.processInfo.systemUptime
            guard history.contains(where: {
                $0.destinationID == source.id && $0.sent.settling(visible: indexed[$0.key]?.frame, at: time)
            }) else { break }
            Thread.sleep(forTimeInterval: 0.016)
        }
        history.removeAll { entry in
            if whileAllowed?()==false {return false}
            if let item = indexed[entry.key] {
                return SentPlacement.leftDisplay(entry.destinationID, layout: layout, visible: item.frame,
                                                 current: WindowAX.rect(entry.window))
            }
            // Keep minimized windows or windows on another Space for later.
            var role: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(entry.window,kAXRoleAttribute as CFString,&role)
            return status == .invalidUIElement || NSRunningApplication(processIdentifier: entry.key.pid) == nil
        }
        // Always discover the source desktop afresh. A window can have been
        // opened or dragged there before this session. History only restores
        // geometry and never determines which windows are allowed to move.
        for (item, w) in candidates(visible, layout: layout, sourceID: source.id,
                                    scope: scope, frontPID: frontPID,whileAllowed:whileAllowed,
                                    skipped:&result.skipped) {
            guard valid(layout,whileAllowed:whileAllowed) else { result.skipped+=1;break }
            guard WindowAX.ordinary(w) else{
                if whileAllowed==nil {result.skipped+=1}
                continue
            }
            guard WindowAX.settable(w,kAXPositionAttribute),
                  let frame = WindowAX.rect(w),
                  layout.owner(of: frame) == source.id else { result.skipped += 1; continue }
            let resize = WindowAX.settable(w, kAXSizeAttribute)
            let prior = history.first {
                $0.key == item.key && $0.destinationID == source.id && CFEqual(w, $0.window)
            }
            let target = prior?.original.restored(on: destination, resizable: resize)
                ?? Layout.map(frame, from: source.usable, to: destination.usable, resizable: resize)
            guard layout.owner(of: target) == destination.id,
                  let actual = WindowAX.move(w, from: frame, to: target, layout: layout,
                                             destination: destination, resizable: resize,whileAllowed:whileAllowed)
            else { result.skipped += 1; continue }
            if !WindowAX.close(actual, target, tolerance: 2) { result.adjusted += 1 }
            history.removeAll { $0.key == item.key }
            history.append(Entry(key: item.key, window: w,
                                 original: SavedPlacement(frame: frame, usable: source.usable),
                                 sent: SentPlacement(frame: actual, sentAt: ProcessInfo.processInfo.systemUptime),
                                 destinationID: destination.id))
            result.moved += 1
        }
        return result
    }
}
