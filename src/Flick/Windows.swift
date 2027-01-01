import Cocoa
import ApplicationServices

struct WindowKey: Hashable {
    let pid: pid_t
    let number: CGWindowID
}

struct VisibleWindow {
    let key: WindowKey
    let frame: CGRect

    static func list(restrictTo pid: pid_t? = nil) -> [VisibleWindow] {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else { return [] }
        return rows.compactMap { row -> VisibleWindow? in
            guard let owner = row[kCGWindowOwnerPID as String] as? Int32, owner > 0,
                  owner != getpid(), pid == nil || owner == pid,
                  row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = row[kCGWindowNumber as String] as? UInt32,
                  let coords = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: coords), !rect.isEmpty else { return nil }
            return VisibleWindow(key: WindowKey(pid: owner, number: id), frame: rect)
        }
    }
}

enum WindowAX {
    // No title access or screenshots. Use geometry only for a unique match if
    // the optional AX -> CGWindowID bridge is unavailable.
    typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let bridge: WindowNumber? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(sym, to: WindowNumber.self)
    }()
    static func number(_ w: AXUIElement) -> CGWindowID? {
        var value: CGWindowID = 0
        guard let bridge, bridge(w, &value) == .success, value > 0 else { return nil }
        return value
    }
    static func value(_ w: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, attribute as CFString, &value) == .success else { return nil }
        return value
    }
    static func settable(_ w: AXUIElement, _ name: String) -> Bool {
        var canSet = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(w,name as CFString,&canSet) == .success && canSet.boolValue
    }
    static func rect(_ w: AXUIElement) -> CGRect? {
        guard let pos = value(w,kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID(),
              let size = value(w,kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &p),
              AXValueGetValue(size as! AXValue, .cgSize, &s),
              s.width > 0, s.height > 0, p.x.isFinite, p.y.isFinite else { return nil }
        return CGRect(origin: p, size: s)
    }
    static func ordinary(_ w: AXUIElement) -> Bool {
        guard value(w, kAXRoleAttribute) as? String == kAXWindowRole,
              value(w, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              value(w, kAXMinimizedAttribute) as? Bool != true,
              value(w,"AXFullScreen") as? Bool != true,
              value(w,kAXModalAttribute) as? Bool != true,
              ((value(w,"AXSheets") as? [AXUIElement]) ?? []).isEmpty else { return false }
        return true
    }

    static func app(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.28)
        return app
    }

    static func matches(_ w: AXUIElement, in visible: [VisibleWindow]) -> VisibleWindow? {
        if let id = number(w) { return visible.first { $0.key.number == id } }
        guard let frame = rect(w) else { return nil }
        let matches = visible.filter { close($0.frame, frame, tolerance: 1.5) }
        return matches.count == 1 ? matches[0] : nil
    }

    static func close(_ a: CGRect, _ b: CGRect, tolerance t: CGFloat = 1) -> Bool {
        abs(a.minX-b.minX) <= t && abs(a.minY-b.minY) <= t &&
        abs(a.width-b.width) <= t && abs(a.height-b.height) <= t
    }

    private static func setPoint(_ w: AXUIElement, _ point: CGPoint) {
        var p = point
        if let v = AXValueCreate(.cgPoint, &p) {
            AXUIElementSetAttributeValue(w,kAXPositionAttribute as CFString,v)
        }
    }
    private static func setSize(_ w: AXUIElement, _ size: CGSize) {
        var s = size
        if let v = AXValueCreate(.cgSize, &s) {
            AXUIElementSetAttributeValue(w,kAXSizeAttribute as CFString,v)
        }
    }

    // AX can report a destination before WindowServer finishes animating
    // there. Expanding in that gap clamps the window to the old screen.
    // Poll only the affected window and only when a resize depends on it.
    private static func settle(_ w:AXUIElement) {
        guard let id=number(w) else{return}
        let deadline=ProcessInfo.processInfo.systemUptime+0.36
        repeat {
            guard let expected=rect(w),
                  let rows=CGWindowListCopyWindowInfo(.optionIncludingWindow,id) as? [[String:Any]],
                  let coords=rows.first?[kCGWindowBounds as String] as? NSDictionary,
                  let actual=CGRect(dictionaryRepresentation:coords) else{return}
            if close(actual,expected,tolerance:0.25) {return}
            Thread.sleep(forTimeInterval:0.016)
        } while ProcessInfo.processInfo.systemUptime<deadline
    }

    // Shrink on the source. Expand only once the window is on its destination.
    static func move(_ w: AXUIElement, from old: CGRect, to target: CGRect,
                     layout: Layout, destination: Display, resizable: Bool,
                     whileAllowed:(()->Bool)?=nil) -> CGRect? {
        let grow=resizable && (target.width>old.width || target.height>old.height)
        let shrink=resizable && (old.width>target.width || old.height>target.height)
        guard whileAllowed?() != false else{return nil}
        if shrink { setSize(w,CGSize(width:min(old.width,target.width),height:min(old.height,target.height))) }
        guard whileAllowed?() != false else{return nil}
        if old.origin != target.origin || shrink {setPoint(w,target.origin)}
        if grow {
            settle(w)
            if let here=rect(w),layout.owner(of:here)==destination.id,here.size != target.size {
                guard whileAllowed?() != false else{return here}
                setSize(w,target.size)
                settle(w)
            }
        }
        if let after=rect(w),after==target,layout.owner(of:after)==destination.id {return after}
        if rect(w)?.origin != target.origin && whileAllowed?() != false {setPoint(w,target.origin)}
        for wait in [0.0,0.035,0.09] {
            if wait>0 {Thread.sleep(forTimeInterval:wait)}
            if let after=rect(w),layout.owner(of:after)==destination.id {return after}
        }
        // Do not leave a window resized on the wrong monitor after a failed transfer.
        if CGDisplayIsActive(layout.main.id) != 0 && CGDisplayIsActive(layout.pad.id) != 0 && whileAllowed?() != false {
            setPoint(w, old.origin)
            if resizable && whileAllowed?() != false { setSize(w, old.size) }
            if whileAllowed?() != false {setPoint(w, old.origin)}
        }
        return nil
    }
}
