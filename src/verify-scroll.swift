// Send a two-contact sequence directly through the production Mac interpreter,
// exclusively to the already visible test panel. ADB "input" is single-touch.
import ApplicationServices
import CoreGraphics
import Foundation
guard CommandLine.arguments.count==4,let panel=Int(CommandLine.arguments[1]),let screen=UInt32(CommandLine.arguments[2]),let pid=Int32(CommandLine.arguments[3]),CGDisplayVendorNumber(screen)==0x4d45,CGDisplaySerialNumber(screen)==0x06060307 else {exit(1)}
let frame=CGDisplayBounds(screen)
let system=AXUIElementCreateSystemWide()
func insideTest()->Bool {
    guard !CGEventSource.buttonState(.combinedSessionState,button:.left),
          !CGEventSource.buttonState(.combinedSessionState,button:.right),
          CGEventSource.flagsState(.combinedSessionState).intersection([.maskAlternate,.maskCommand,.maskControl,.maskShift]).isEmpty else{return false}
    let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
    guard let w=windows.first(where:{ ($0[kCGWindowNumber as String] as? Int)==panel }),
          (w[kCGWindowOwnerPID as String] as? Int32) == pid,
          (w[kCGWindowOwnerName as String] as? String)=="verify-touch",
          CGDisplayBounds(screen)==frame,CGDisplayIsInMirrorSet(screen)==0 else{return false}
    for offset in [CGPoint.zero,CGPoint(x:-190,y:-16),CGPoint(x:180,y:-16),CGPoint(x:70,y:15),CGPoint(x:-140,y:70),CGPoint(x:0,y:40)] {
        var element:AXUIElement?
        var owner:pid_t=0
        guard AXUIElementCopyElementAtPosition(system,Float(frame.midX+offset.x),Float(frame.midY+offset.y),&element) == .success,
              let element,AXUIElementGetPid(element,&owner) == .success,owner==pid else {return false}
    }
    return true
}
guard insideTest() else {print("No topmost test panel");exit(2)}
if CommandLine.arguments[0].hasSuffix("checkpanel") {exit(0)}
let inj=InputInjector()
for (act,n,y) in [(0,1,32767),(1,2,32767),(1,2,33040),(1,2,33500),(1,2,34100),(1,1,34100),(2,1,34100)] {
    guard insideTest() else {inj.cancelGesture();exit(3)}
    inj.handle(Touch(action:act,pointerId:0,pointerCount:n,x:32767,y:y), displayID:screen)
    Thread.sleep(forTimeInterval:0.021)
}
inj.cancelGesture()
