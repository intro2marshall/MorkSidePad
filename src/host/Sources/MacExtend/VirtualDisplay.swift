import CGVirtualDisplayPrivate
import CoreGraphics
import Foundation

/// A virtual monitor macOS treats as real. The ONLY file touching the private CGVirtualDisplay API.
/// The display exists while `display` is referenced; `destroy()` (or process exit) removes it.
final class VirtualDisplay {
    // Fixed IDs so macOS remembers where you placed the display in System Settings → Displays.
    private static let vendorID: UInt32 = 0x4D45 // "ME"
    private static let productID: UInt32 = 0x0606
    private static let serialNum: UInt32 = 0x06060307

    // Verified on macOS 26.2 (see CHANGELOG): with hiDPI = 1, mode sizes are in POINTS and macOS
    // backs a HiDPI mode with points × 2 pixels. It also lists a 1x duplicate and may pick it,
    // so selectMode() switches to the exact mode we want.

    private var display: CGVirtualDisplay?
    private let queue = DispatchQueue(label: "macextend.virtualdisplay")
    let name: String
    let hiDPI: Bool
    let scale: Double
    private(set) var requestedHz: Int
    private var metrics:PadPanel?
    func requestHz(_ hz:Int) {requestedHz=min(144,max(30,hz))}
    let nativePoints: Bool
    let sizing: Config.Sizing
    private var profiles=[PadDesktop]()
    var currentHz: Double { CGDisplayCopyDisplayMode(displayID)?.refreshRate ?? 0 }
    private(set) var displayID: CGDirectDisplayID = 0

    init(name: String, hiDPI: Bool, scale: Double, hz: Int, nativePoints: Bool, sizing: Config.Sizing) {
        self.sizing = sizing
        self.requestedHz = hz
        self.nativePoints = nativePoints
        self.name = name
        self.hiDPI = hiDPI
        self.scale = scale
    }

    /// Creates the display sized for the phone. Returns false if the private API is unavailable.
    func create(widthPx: Int, heightPx: Int, dpi: Int) -> Bool {
        guard NSClassFromString("CGVirtualDisplay") != nil else {
            Log.error("CGVirtualDisplay class not found: private API changed on this macOS")
            return false
        }
        guard let panel=PadPanel(width:widthPx,height:heightPx,dpi:dpi) else{return false}
        metrics=panel
        // Inserting a virtual panel can temporarily change the resolution
        // CoreGraphics reports for the built-in screen. Sample it beforehand.
        let initialReference = hiDPI && sizing == .main ? panel.current:nil
        profiles = hiDPI ? panel.candidates() : []
        // Cover the largest 2x backing in either orientation, without changing
        // the receiver's HEVC frame size.
        let base = max(widthPx,heightPx)
        let maxDesktop = max(Int((Double(base)/min(scale,1.5)).rounded(.up)),profiles.map{$0.width}.max() ?? 0)
        let longSide = UInt32(hiDPI ? 2*maxDesktop : base)
        let d = CGVirtualDisplayDescriptor()
        d.setDispatchQueue(queue)
        d.name = name
        d.maxPixelsWide = longSide
        d.maxPixelsHigh = longSide
        let mm=panel.millimeters
        d.sizeInMillimeters=widthPx>=heightPx ? mm:CGSize(width:mm.height,height:mm.width)
        d.vendorID = Self.vendorID
        d.productID = Self.productID
        d.serialNum = Self.serialNum
        // No callback is needed. The session already tears down on capture loss.

        guard let vd = CGVirtualDisplay(descriptor: d) else {
            Log.error("CGVirtualDisplay(descriptor:) returned nil")
            return false
        }
        display = vd
        displayID = vd.displayID
        guard apply(widthPx: widthPx, heightPx: heightPx,initialReference: initialReference) else { destroy(); return false }
        return waitUntilOnline()
    }

    /// Switches to the portrait/landscape (or new) size. Falls back to destroy+recreate.
    func resize(widthPx: Int, heightPx: Int, dpi: Int) -> Bool {
        if let current=PadPanel(width:widthPx,height:heightPx,dpi:dpi),current==metrics,
           apply(widthPx: widthPx, heightPx: heightPx), waitUntilOnline() { return true }
        Log.info("applySettings failed on resize; recreating display")
        destroy()
        return create(widthPx: widthPx, heightPx: heightPx, dpi: dpi)
    }

    func destroy() {
        guard display != nil else { return }
        display = nil
        Log.info("virtual display \(displayID) removed")
        displayID = 0
    }

    /// Current pixel and point size as macOS reports it.
    func currentMode() -> (pixelW: Int, pixelH: Int, pointW: Int, pointH: Int)? {
        guard displayID != 0, let m = CGDisplayCopyDisplayMode(displayID) else { return nil }
        return (m.pixelWidth, m.pixelHeight, m.width, m.height)
    }

    private func apply(widthPx: Int, heightPx: Int, initialReference:PadDesktop?=nil) -> Bool {
        guard let display else { return false }
        let s = CGVirtualDisplaySettings()
        s.hiDPI = hiDPI ? 1 : 0
        let divisor = hiDPI ? scale : 1.0
        let portrait=widthPx<heightPx
        guard let metrics else{return false}
        let panel=hiDPI
        let target:PadDesktop?
        switch sizing {
        case .main: target=initialReference ?? metrics.current ?? metrics.touch
        case .touch: target=metrics.touch
        case .manual: target=nil
        }
        let (w,h)=(panel ? target:nil)?.oriented(portrait)
            ?? (Int((Double(widthPx)/divisor).rounded()),Int((Double(heightPx)/divisor).rounded()))
        // Only the requested orientation: with both listed, macOS keeps the old one on rotation
        // and refuses to switch for a while (CGError 1001). Rotation re-applies settings.
        var sizes = [(w,h)]
        if hiDPI {
            // Each HiDPI mode also provides a 1x counterpart. The 1440x900
            // Retina preset additionally makes the native 2880x1800 mode available.
            for k in [1.5, 2.0] {
                let x=Int((Double(widthPx)/k).rounded()), y=Int((Double(heightPx)/k).rounded())
                if !sizes.contains(where: { $0.0 == x && $0.1 == y }) {sizes.append((x,y))}
            }
        }
        if panel {
            for profile in profiles {
                let (x,y)=profile.oriented(portrait)
                if !sizes.contains(where: { $0.0 == x && $0.1 == y }) {sizes.append((x,y))}
            }
            // macOS uses the first backing as the native surface. If the
            // matched desktop is first, 1x choices larger than its backing
            // disappear. Advertise the actual panel first, select the user's
            // logical desktop separately in waitUntilOnline().
            if let native=sizes.firstIndex(where:{$0.0*2==widthPx && $0.1*2==heightPx}) {
                sizes.swapAt(0,native)
            }
        }
        s.modes = sizes.map { CGVirtualDisplayMode(width:UInt($0.0),height:UInt($0.1),refreshRate:Double(requestedHz)) }
        guard display.apply(s) else { return false }
        Log.info("virtual display \(displayID) mode requested \(w)x\(h) pt (hiDPI=\(hiDPI), phone \(widthPx)x\(heightPx) px)")
        pendingMode = nativePoints ? (widthPx,heightPx) : (w,h)
        return true
    }

    private var pendingMode: (w: Int, h: Int)?

    /// Makes sure the exact mode (point size + HiDPI-ness) is active. macOS sometimes picks the 1x
    /// duplicate the first time it sees this display. Switching modes from THIS process leaves its
    /// CoreGraphics cache stale (later rotations become invisible to it, verified on macOS 26.2), so
    /// the switch runs in a short-lived child: `macextend set-mode`.
    private func selectMode() -> Bool {
        guard let want = pendingMode else { return false }
        if let m = currentMode(), m.pointW == want.w, m.pointH == want.h, m.pixelW == want.w * (hiDPI && !nativePoints ? 2 : 1), m.pixelH == want.h * (hiDPI && !nativePoints ? 2 : 1), abs(currentHz - Double(requestedHz)) < 0.75 {
            return true
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        p.arguments = ["set-mode", "\(displayID)", "\(want.w)", "\(want.h)", hiDPI && !nativePoints ? "1" : "0", String(requestedHz)]
        do { try p.run() } catch { Log.error("set-mode: \(error)"); return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// Child-process side of selectMode(). Returns the process exit code.
    static func setMode(displayID: CGDirectDisplayID, pointW: Int, pointH: Int, hiDPI: Bool, hz: Int) -> Int32 {
        guard PadMirror.standalone(displayID) else { return 1 }
        for _ in 0..<6 {
            let opts = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
            let all = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] ?? []
            let factor = hiDPI ? 2 : 1
            if let mode = all.first(where: { $0.width == pointW && $0.height == pointH && $0.pixelWidth == pointW * factor && $0.pixelHeight == pointH * factor && abs($0.refreshRate-Double(hz)) < 0.75 }) {
                if PadMirror.setTabletMode(mode, on:displayID) { Log.info("set-mode: \(pointW)x\(pointH) pt hiDPI=\(hiDPI) applied") ; return 0 }
            }
            usleep(50_000)
        }
        Log.error("set-mode: \(pointW)x\(pointH) pt hiDPI=\(hiDPI) not offered for display \(displayID)")
        return 1
    }

    /// Polls (up to 4 s) until macOS lists the display in the requested mode.
    private func waitUntilOnline() -> Bool {
        for attempt in 0..<80 {
            var ids = [CGDirectDisplayID](repeating: 0, count: 16)
            var count: UInt32 = 0
            CGGetActiveDisplayList(16, &ids, &count)
            if ids.prefix(Int(count)).contains(displayID), let m = currentMode(), let want = pendingMode {
                let matched = m.pointW == want.w && m.pointH == want.h && m.pixelW == want.w*(hiDPI && !nativePoints ? 2 : 1) && m.pixelH == want.h*(hiDPI && !nativePoints ? 2 : 1) && abs(currentHz-Double(requestedHz))<0.75
                if !matched {
                    if attempt % 12 == 0 { _ = selectMode() }
                    if attempt < 55 { _ = CFRunLoopRunInMode(.defaultMode, 0.05, false); continue }
                    Log.info("system selected an alternate mode, real refresh \(currentHz)")
                }
                Log.info("virtual display \(displayID) online: \(m.pixelW)x\(m.pixelH) px, \(m.pointW)x\(m.pointH) pt at \(currentHz) Hz")
                return true
            }
            // Spin the run loop: CoreGraphics refreshes this process's view of displays from
            // run-loop callbacks, so a plain sleep would keep reading a stale mode list.
            if CFRunLoopRunInMode(.defaultMode, 0.05, false) == .finished { usleep(50_000) }
        }
        Log.error("virtual display \(displayID) did not reach the requested mode within 4 s")
        return false
    }
}
