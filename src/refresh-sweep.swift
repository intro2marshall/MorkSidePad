import AppKit
import QuartzCore
import CoreGraphics
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
func displayID(_ s:NSScreen)->CGDirectDisplayID { (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
guard let screen=NSScreen.screens.first(where:{ v in
 let id=displayID(v)
 return id != 0 && CGDisplayIsActive(id) != 0 && CGDisplayIsInMirrorSet(id)==0 && CGDisplayVendorNumber(id)==0x4d45 && CGDisplayModelNumber(id)==0x606 && CGDisplaySerialNumber(id)==0x06060307
}) else { exit(1) }
let displayId=displayID(screen), hz=Int((CGDisplayCopyDisplayMode(displayID(screen))?.refreshRate ?? 0).rounded())
let bounds=screen.visibleFrame
let scale:CGFloat=screen.backingScaleFactor>1 ? 0.5:1
let w=CGFloat(482)*scale,h=CGFloat(54)*scale
let frame=NSRect(x:bounds.midX-w/2,y:bounds.minY+64*scale,width:w,height:h)
let panel=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
panel.setFrame(frame,display:false)
panel.isFloatingPanel=true
panel.level = .floating
panel.hidesOnDeactivate=false
panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
panel.backgroundColor = .clear
panel.isOpaque=false
panel.ignoresMouseEvents=true
panel.hasShadow=false
let root=NSView(frame:NSRect(origin:.zero,size:frame.size))
root.wantsLayer=true
let bg=root.layer!
bg.backgroundColor=NSColor(srgbRed:0.036,green:0.07,blue:0.1,alpha:0.97).cgColor
bg.cornerRadius=h/2
panel.contentView=root
let title=CATextLayer()
title.frame=CGRect(x:23*scale,y:12*scale,width:130*scale,height:31*scale)
title.contentsScale=screen.backingScaleFactor
title.font=NSFont.systemFont(ofSize:22*scale,weight:.medium)
title.fontSize=22*scale;title.foregroundColor=NSColor.white.cgColor
title.string="\(hz) Hz 测试"
bg.addSublayer(title)
let track=CALayer();track.frame=CGRect(x:169*scale,y:21*scale,width:286*scale,height:12*scale)
track.cornerRadius=6*scale;track.backgroundColor=NSColor.white.withAlphaComponent(0.22).cgColor
bg.addSublayer(track)
let mark=CALayer()
mark.bounds=CGRect(x:0,y:0,width:48*scale,height:12*scale)
mark.cornerRadius=6*scale;mark.backgroundColor=NSColor(srgbRed:0.3,green:0.96,blue:0.75,alpha:1).cgColor
mark.position=CGPoint(x:24*scale,y:6*scale);track.addSublayer(mark)
let ani=CABasicAnimation(keyPath:"position.x")
ani.fromValue=24*scale;ani.toValue=262*scale
ani.duration=0.61;ani.autoreverses=true;ani.repeatCount = .infinity;ani.timingFunction=CAMediaTimingFunction(name:.linear)
ani.preferredFrameRateRange=CAFrameRateRange(minimum:Float(hz),maximum:Float(hz),preferred:Float(hz))
mark.add(ani,forKey:"displayMotion")
guard panel.screen.map(displayID)==displayId else {exit(2)}
panel.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline:.now()+0.23) {
 guard panel.isVisible, panel.screen.map(displayID)==displayId, panel.occlusionState.contains(.visible) else {exit(3)}
 print("READY id=\(displayId) rate=\(hz)");fflush(stdout)
}
let duration=Double(CommandLine.arguments.dropFirst().first ?? "10") ?? 10
DispatchQueue.main.asyncAfter(deadline:.now()+duration){panel.orderOut(nil);app.terminate(nil)}
app.run()
