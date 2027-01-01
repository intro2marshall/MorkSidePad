import AppKit
import CoreGraphics

// Measures only the two size samples from this build or the installed controller.
@main struct SizeProbe {
    static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        guard let air=DisplaySizing.referenceDisplay(),CGDisplayIsBuiltin(air) != 0,
              let pad=NSScreen.screens.compactMap({ ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }).first(where:{
                CGDisplayVendorNumber($0)==0x4D45 && CGDisplayModelNumber($0)==0x0606 && CGDisplaySerialNumber($0)==0x06060307 &&
                    CGDisplayIsMain($0)==0 && CGDisplayIsInMirrorSet($0)==0 && CGDisplayIsBuiltin($0)==0
              }) else {exit(2)}
        let pid:pid_t
        let installed=CommandLine.arguments.contains("--installed")
        if installed {
            let targets=NSRunningApplication.runningApplications(withBundleIdentifier:"local.padside.xiaomi6pro").filter{
                $0.bundleURL?.path=="/Applications/MorkSidePad.app" && !$0.isTerminated
            }
            guard targets.count==1 else{exit(3)}
            pid=targets[0].processIdentifier
        } else {
            pid=getpid()
            guard let art=NSImage(contentsOfFile:"src/assets/PadSide.icns"),
                  SizeComparison.shared.show(pad:pad,artwork:art) else{exit(4)}
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.40){
            let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
            var records=[[String:Any]]()
            for id in [air,pad] {
                let bounds=CGDisplayBounds(id)
                let mm=id==air ? CGDisplayScreenSize(id):DisplaySizing.panelMM
                guard let mode=CGDisplayCopyDisplayMode(id) else {exit(5)}
                for win in windows {
                    guard (win[kCGWindowOwnerPID as String] as? Int32)==pid,
                          (win[kCGWindowLayer as String] as? Int)==Int(CGWindowLevelForKey(.floatingWindow)),
                          let number=win[kCGWindowNumber as String] as? Int,
                          let raw=win[kCGWindowBounds as String] as? [String:Any],
                          let r=CGRect(dictionaryRepresentation:raw as CFDictionary),
                          r.size==SizeSample.size,bounds.contains(r) else{continue}
                    records.append(["id":number,"width":mode.width,"height":mode.height,
                                    "mmX":mm.width,"mmY":mm.height,"backing":mode.pixelWidth,
                                    "x":r.minX-bounds.minX,"y":r.minY-bounds.minY])
                }
            }
            guard records.count==2 else{exit(6)}
            let json=try! JSONSerialization.data(withJSONObject:records,options:.sortedKeys)
            print(String(decoding:json,as:UTF8.self))
            fflush(stdout)
        }
        DispatchQueue.global().async {
            _=readLine()
            DispatchQueue.main.async{SizeComparison.shared.hide();app.terminate(nil)}
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+6.5){SizeComparison.shared.hide();app.terminate(nil)}
        app.run()
    }
}
