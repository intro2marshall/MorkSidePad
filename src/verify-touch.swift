import AppKit
import QuartzCore
import CoreGraphics

let app=NSApplication.shared
let allowedWheelPID=ProcessInfo.processInfo.environment["PADSIDE_TEST_SOURCE"].flatMap{Int64($0)}
app.setActivationPolicy(.accessory)
func tabletID(_ s:NSScreen) -> CGDirectDisplayID {
    (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
}
guard let s=NSScreen.screens.first(where:{ v in
    let id=tabletID(v)
    return id != 0 && CGDisplayIsActive(id) != 0 && CGDisplayIsInMirrorSet(id)==0 && CGDisplayVendorNumber(id)==0x4d45 && CGDisplayModelNumber(id)==0x606 && CGDisplaySerialNumber(id)==0x06060307
}) else {print("No independent tablet");exit(1)}
let displayId=tabletID(s), frame=s.frame
let scale=CGFloat(min(frame.width/2880,frame.height/1800))
let hz=Int((CGDisplayCopyDisplayMode(displayId)?.refreshRate ?? 0).rounded())
let size=NSSize(width:1360*scale,height:600*scale)
let duration=max(Double(CommandLine.arguments.dropFirst().first ?? "12") ?? 12, 2)
let box=NSRect(x:frame.midX-size.width/2,y:frame.midY-size.height/2,width:size.width,height:size.height)
let panel=NSPanel(contentRect:box,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
panel.setFrame(box,display:false)
panel.level = .floating
panel.isFloatingPanel=true
panel.becomesKeyOnlyIfNeeded=true
panel.hidesOnDeactivate=false
panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
panel.backgroundColor = .clear
panel.isOpaque=false
panel.hasShadow=true
let mint=NSColor(srgbRed:0.32,green:0.94,blue:0.74,alpha:1)
let dim=NSColor.white.withAlphaComponent(0.68)
func report(_ msg:String){ print("\(msg)");fflush(stdout) }
final class Probe:NSView {
    var left=0,dragged=0,up=0,right=0,scrolls=0
    let info=CATextLayer()
    let puck=CALayer()
    override var acceptsFirstResponder:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func hitTest(_ point:NSPoint)->NSView? {bounds.contains(point) ? self:nil}
    func mark(_ event:NSEvent,_ text:String){
        let p=convert(event.locationInWindow,from:nil)
        CATransaction.begin();CATransaction.setDisableActions(true)
        puck.position=p
        puck.opacity=1
        info.string=text
        CATransaction.commit()
        if event.type != .leftMouseDragged || dragged==1 {
            report("EVENT \(text) onTablet=\(bounds.contains(p)) centerOffset=(\(Int((p.x-bounds.midX)/scale)),\(Int((p.y-bounds.midY)/scale))) clicks=\(event.type == .leftMouseDown ? event.clickCount:0)")
        }
    }
    override func mouseDown(with e:NSEvent){left+=1;mark(e,e.clickCount==2 ? "双击":"点按")}
    override func mouseDragged(with e:NSEvent){dragged+=1;mark(e,"拖动")}
    override func mouseUp(with e:NSEvent){up+=1;mark(e,"抬起")}
    override func rightMouseDown(with e:NSEvent){right+=1;mark(e,"长按右键")}
    override func rightMouseUp(with e:NSEvent){mark(e,"长按结束")}
    var lastScroll=0.0,sumX=0.0,sumY=0.0,startScroll=0.0
    override func scrollWheel(with e:NSEvent){
        if let allowedWheelPID,e.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) != allowedWheelPID {return}
        let current=ProcessInfo.processInfo.systemUptime
        if current-lastScroll>0.15 {startScroll=current;sumX=0;sumY=0;mark(e,"滚动")}
        let before=lastScroll
        lastScroll=current;scrolls+=1
        sumX+=e.scrollingDeltaX;sumY+=e.scrollingDeltaY
        if current-before>0.15 || scrolls % 12 == 0 {
            report("SCROLL at=\(Int((current-startScroll)*1000))ms precise=\(e.hasPreciseScrollingDeltas) dx=\(Int(sumX)) dy=\(Int(sumY))")
        }
    }
}
let root=Probe(frame:NSRect(origin:.zero,size:size))
root.wantsLayer=true
let bg=root.layer!
bg.backgroundColor=NSColor(srgbRed:0.043,green:0.083,blue:0.123,alpha:0.98).cgColor
bg.cornerRadius=54*scale
bg.borderColor=NSColor.white.withAlphaComponent(0.2).cgColor
bg.borderWidth=1
bg.masksToBounds=true
panel.contentView=root
func textLayer(_ text:String,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ fontSize:CGFloat,_ weight:NSFont.Weight,_ color:NSColor,_ layer:CATextLayer=CATextLayer()){
    layer.string=text;layer.font=NSFont.systemFont(ofSize:fontSize*scale,weight:weight)
    layer.fontSize=fontSize*scale
    layer.foregroundColor=color.cgColor
    layer.frame=CGRect(x:x*scale,y:y*scale,width:width*scale,height:fontSize*1.55*scale)
    layer.contentsScale=s.backingScaleFactor
    bg.addSublayer(layer)
}
textLayer("Xiaomi Pad 6 Pro    /    USB",71,465,870,35,.medium,mint)
textLayer("\(hz) Hz",1125,465,210,35,.semibold,mint)
textLayer("触控与刷新率测试",68,320,1100,72,.semibold,.white)
textLayer("点按、拖动或长按可测试触控",72,212,1080,40,.regular,dim)
textLayer("",1038,212,310,40,.medium,mint,root.info)
let track=CALayer()
track.backgroundColor=NSColor.white.withAlphaComponent(0.13).cgColor
track.frame=CGRect(x:78*scale,y:97*scale,width:1204*scale,height:20*scale)
track.cornerRadius=10*scale
bg.addSublayer(track)
let mark=CALayer()
mark.bounds=CGRect(x:0,y:0,width:170*scale,height:20*scale)
mark.backgroundColor=mint.cgColor
mark.position=CGPoint(x:85*scale,y:10*scale)
mark.cornerRadius=10*scale
track.addSublayer(mark)
let ani=CABasicAnimation(keyPath:"position.x")
ani.fromValue=85*scale;ani.toValue=1119*scale
ani.duration=0.88;ani.autoreverses=true;ani.repeatCount = .infinity;ani.timingFunction=CAMediaTimingFunction(name:.linear)
ani.preferredFrameRateRange=CAFrameRateRange(minimum:Float(hz),maximum:Float(hz),preferred:Float(hz))
mark.add(ani,forKey:"displayMotion")
root.puck.bounds=CGRect(x:0,y:0,width:50*scale,height:50*scale)
root.puck.backgroundColor=mint.withAlphaComponent(0.32).cgColor
root.puck.borderWidth=3*scale
root.puck.borderColor=mint.cgColor
root.puck.cornerRadius=25*scale
root.puck.opacity=0
bg.addSublayer(root.puck)
guard panel.screen.map(tabletID)==displayId else {print("Panel not on tablet");exit(2)}
panel.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
    guard panel.isVisible, panel.screen.map(tabletID)==displayId, panel.occlusionState.contains(.visible) else {exit(3)}
    report("READY id=\(displayId) rate=\(hz) surface=\(panel.windowNumber) scale=\(scale)")
}
DispatchQueue.main.asyncAfter(deadline:.now()+duration){
    report("END left=\(root.left) up=\(root.up) dragged=\(root.dragged) right=\(root.right) scroll=\(root.scrolls)")
    panel.orderOut(nil);app.terminate(nil)
}
app.run()
