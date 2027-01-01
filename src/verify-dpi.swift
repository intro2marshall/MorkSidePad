import AppKit
import QuartzCore
import CoreGraphics

let app=NSApplication.shared
app.setActivationPolicy(.accessory)
func number(_ s:NSScreen)->CGDirectDisplayID{
    (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
}
guard let screen=NSScreen.screens.first(where:{ s in
    let d=number(s)
    return CGDisplayVendorNumber(d)==0x4D45 && CGDisplayModelNumber(d)==0x606 &&
        CGDisplaySerialNumber(d)==0x06060307 && CGDisplayIsInMirrorSet(d)==0 &&
        CGDisplayIsBuiltin(d)==0 && CGDisplayIsMain(d)==0
}),let mode=CGDisplayCopyDisplayMode(number(screen)),mode.width>mode.height,mode.width>=768,
mode.pixelWidth==2*mode.width,mode.pixelHeight==2*mode.height,screen.backingScaleFactor==2,abs(mode.refreshRate-144)<0.6 else {exit(2)}
let rect=screen.frame
var windows=[NSPanel]()
let dark=NSColor(srgbRed:0.044,green:0.073,blue:0.119,alpha:1)
let mint=NSColor(srgbRed:0.42,green:0.985,blue:0.816,alpha:1)
func makePanel(cx:CGFloat,cy:CGFloat,w:CGFloat,h:CGFloat,corner:CGFloat)->NSView {
    let box=CGRect(x:rect.minX+cx-w/2,y:rect.minY+cy-h/2,width:w,height:h)
    let panel=NSPanel(contentRect:box,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
    panel.setFrame(box,display:false)
    panel.level = .floating
    panel.hidesOnDeactivate=false
    panel.ignoresMouseEvents=true
    panel.isOpaque=false
    panel.backgroundColor = .clear
    panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
    panel.hasShadow=false
    let view=NSView(frame:CGRect(origin:.zero,size:box.size))
    view.wantsLayer=true
    view.layer?.backgroundColor=dark.cgColor
    view.layer?.cornerRadius=corner
    panel.contentView=view
    windows.append(panel)
    return view
}
func square(_ view:NSView,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ radius:CGFloat){
    let l=CALayer()
    l.frame=CGRect(x:x,y:y,width:size,height:size)
    l.cornerRadius=radius
    l.backgroundColor=mint.cgColor
    view.layer?.addSublayer(l)
}
let view=makePanel(cx:(rect.width/2).rounded(),cy:(rect.height/2).rounded(),w:336,h:140,corner:25)
square(view,20,20,100,21)
let check=NSImageView(frame:NSRect(x:46,y:46,width:48,height:48))
check.image=NSImage(systemSymbolName:"checkmark",accessibilityDescription:"")?.withSymbolConfiguration(.init(pointSize:38,weight:.bold))
check.contentTintColor=dark
view.addSubview(check)
func label(_ text:String,_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight,_ color:NSColor) {
    let l=NSTextField(labelWithString:text)
    l.font=NSFont.systemFont(ofSize:size,weight:weight)
    l.textColor=color
    l.sizeToFit()
    l.setFrameOrigin(CGPoint(x:144,y:y))
    view.addSubview(l)
}
label("\(mode.width) × \(mode.height) 点",75,21,.semibold,.white)
label("2880 × 1800  ·  144 Hz",44,14,.medium,mint)
for x in [32.0,rect.width-32.0] {
    for y in [64.0,rect.height-64.0] {
        let marker=makePanel(cx:x,cy:y,w:20,h:20,corner:5)
        square(marker,4,4,12,3)
    }
}
for p in windows {
    guard p.screen.map(number)==number(screen) else {exit(3)}
    p.orderFrontRegardless()
}
DispatchQueue.main.asyncAfter(deadline:.now()+0.34){
    guard windows.allSatisfy({$0.screen.map(number)==number(screen) && $0.occlusionState.contains(.visible)}) else {exit(4)}
    print("READY \(mode.width)x\(mode.height) points, \(mode.pixelWidth)x\(mode.pixelHeight) backing pixels, 144 Hz, marker 100x100 points");fflush(stdout)
}
let start=DispatchTime.now()
@MainActor func finish(){
    for p in windows {p.orderOut(nil)}
    app.terminate(nil)
}
DispatchQueue.global().async {
    _=readLine()
    DispatchQueue.main.async {finish()}
}
DispatchQueue.main.asyncAfter(deadline:start+8){finish()}
app.run()
