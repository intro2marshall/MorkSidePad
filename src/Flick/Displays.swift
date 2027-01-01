import AppKit
import CoreGraphics

enum PadScreens {
    static func tablet() -> Layout? {
        current()?.forTablet { CGDisplayIsBuiltin($0) != 0 }
    }

    // The AX worker must not read NSScreen or the controller's UI state.
    static func tabletReady(_ layout:Layout, primary:UInt32) -> Bool {
        guard let session=CGSessionCopyCurrentDictionary() as? [String:Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              CGMainDisplayID()==primary,CGDisplayIsAsleep(primary)==0,
              CGDisplayIsBuiltin(layout.main.id) != 0,
              CGDisplayVendorNumber(layout.pad.id)==0x4D45,
              CGDisplayModelNumber(layout.pad.id)==0x0606,
              CGDisplaySerialNumber(layout.pad.id)==0x06060307 else{return false}
        return [layout.main,layout.pad].allSatisfy {
            CGDisplayIsActive($0.id) != 0 && CGDisplayIsAsleep($0.id)==0 &&
            CGDisplayIsInMirrorSet($0.id)==0 && CGDisplayBounds($0.id)==$0.bounds
        }
    }

    static func current() -> Layout? {
        precondition(Thread.isMainThread)
        let primary = CGMainDisplayID()
        let top = CGDisplayBounds(primary).height
        let displays = NSScreen.screens.compactMap { screen -> Display? in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                  CGDisplayIsInMirrorSet(id) == 0, CGDisplayIsActive(id) != 0 else { return nil }
            let v = screen.visibleFrame
            let usable = CGRect(x: v.minX, y: top - v.maxY, width: v.width, height: v.height)
            guard !usable.isEmpty else { return nil }
            return Display(id: id, bounds: CGDisplayBounds(id), usable: usable)
        }
        // Matches the virtual display descriptor in PadSide. Never substitute
        // the first external monitor, even when the USB connection is lost.
        let pads = displays.filter {
            CGDisplayVendorNumber($0.id) == 0x4D45 && CGDisplayModelNumber($0.id) == 0x0606 &&
            CGDisplaySerialNumber($0.id) == 0x06060307
        }
        guard pads.count == 1, let pad = pads.first, pad.id != primary,
              let main = displays.first(where: { $0.id == primary }) else { return nil }
        return Layout(main: main, pad: pad, others: displays.filter { $0.id != main.id && $0.id != pad.id })
    }
}

// The listener never swallows a native trackpad event. Protect the user's
// existing Spaces shortcut if it could also react to a four-finger swipe.
enum SpacesGuard {
    static func mayConflict() -> Bool {
        let local = CFPreferencesCopyAppValue("TrackpadFourFingerHorizSwipeGesture" as CFString,
                                              "com.apple.AppleMultitouchTrackpad" as CFString) as? NSNumber
        let host = CFPreferencesCopyValue("com.apple.trackpad.fourFingerHorizSwipeGesture" as CFString,
                                          kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                          kCFPreferencesCurrentHost) as? NSNumber
        let flags = [local,host].compactMap { $0?.intValue }
        if !flags.isEmpty && flags.allSatisfy({ $0 == 0 }) { return false }
        return multipleSpaces() ?? true
    }

    private static func multipleSpaces() -> Bool? {
        typealias Connection = @convention(c) () -> UInt32
        typealias Spaces = @convention(c) (UInt32) -> Unmanaged<CFArray>?
        let scope = UnsafeMutableRawPointer(bitPattern: -2)
        guard let conn = dlsym(scope, "SLSMainConnectionID"), let copy = dlsym(scope, "SLSCopyManagedDisplaySpaces")
        else { return nil }
        let cid = unsafeBitCast(conn, to: Connection.self)()
        guard let raw = unsafeBitCast(copy, to: Spaces.self)(cid)?.takeRetainedValue(),
              let groups = raw as? [[String: Any]], !groups.isEmpty else { return nil }
        for group in groups {
            guard let spaces = group["Spaces"] as? [Any], !spaces.isEmpty else { return nil }
            if spaces.count > 1 { return true }
        }
        return false
    }
}
