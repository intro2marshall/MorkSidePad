import AppKit
import CoreGraphics
for s in NSScreen.screens {
    guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {continue}
    let id = n.uint32Value
    guard let m = CGDisplayCopyDisplayMode(id) else {continue}
    let b = CGDisplayBounds(id)
    print("\(s.localizedName) id=\(id) main=\(CGDisplayIsMain(id)) mirror=\(CGDisplayIsInMirrorSet(id)) active=\(CGDisplayIsActive(id)) origin=\(Int(b.minX)),\(Int(b.minY)) logical=\(m.width)x\(m.height) native=\(m.pixelWidth)x\(m.pixelHeight) hz=\(m.refreshRate)")
}
