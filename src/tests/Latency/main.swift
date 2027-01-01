import AppKit
import QuartzCore

// A self-owned, non-activating test strip on the verified extension only.
// Display test uses no input. Optional direct-touch checks are confined to this strip.
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
let direct=CommandLine.arguments.contains("--direct")
let wide=CommandLine.arguments.contains("--grid")
let quiet=CommandLine.arguments.contains("--quiet")
let scrollTest=CommandLine.arguments.contains("--scroll") && quiet && direct
let wheelTest=scrollTest && CommandLine.arguments.contains("--wheel")
let menuTest=CommandLine.arguments.contains("--menu")
let motionTest=CommandLine.arguments.contains("--motion")
let burstTest=CommandLine.arguments.contains("--bursts") && quiet && !direct
let dragTest=CommandLine.arguments.contains("--drag") && quiet && direct
guard PadTarget()?.screen != nil else{exit(1)}
let pad=PadTarget(),screen=pad!.screen!
let displayRect=screen.frame,w=displayRect.width,h=displayRect.height
let menuHeight=displayRect.maxY-screen.visibleFrame.maxY
if menuTest && (!direct || wide || quiet || !(16...56).contains(menuHeight)) {exit(3)}
if direct && !wheelTest {
    guard #available(macOS 27.0,*),screen.touchCapabilities.contains(.multiTouch) else{exit(2)}
}
let area=quiet || menuTest ? displayRect:wide && direct ? CGRect(x:displayRect.minX+8,y:displayRect.minY+27,width:w-16,height:h-62).integral:direct ? CGRect(x:displayRect.minX+w*0.12,y:displayRect.maxY-h*0.31,width:w*0.76,height:h*0.25).integral :
    CGRect(x:displayRect.midX-111,y:displayRect.minY+65,width:222,height:34).integral
let panel=NSPanel(contentRect:area,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
func write(_ s:String){print(s);fflush(stdout)}
func now()->UInt64{DispatchTime.now().uptimeNanoseconds}
final class Monitor:NSGestureRecognizer {
    func record(_ e:NSEvent,_ what:String){
        guard let view=view, let touch=e.touches(matching:.any,in:view).first(where:{$0.type == .direct}) else {return}
        let p=touch.location(in:view)
        let wx=(area.minX-displayRect.minX+p.x)/w
        let wy=(displayRect.maxY-area.maxY+p.y)/h
        write("DIRECT \(what) \(now()) \(wx) \(wy) \(e.timestamp)")
        if dragTest {
            // This layer has no animation. Only actual direct AppKit
            // positions can cause a new image. The panel owns the hit path.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ball.position=CGPoint(x:p.x,y:p.y+48)
            CATransaction.commit()
            CATransaction.flush()
            return
        }
        if what=="begin" {
            let ep=view.convert(e.locationInWindow,from:nil)
            write("EVENT \((area.minX-displayRect.minX+ep.x)/w) \((displayRect.maxY-area.maxY+ep.y)/h)")
            pulse()
        }
    }
    override func touchesBegan(with event:NSEvent){record(event,"begin")}
    override func touchesMoved(with event:NSEvent){record(event,"move")}
    override func touchesEnded(with event:NSEvent){record(event,"end")}
    override func touchesCancelled(with event:NSEvent){record(event,"cancel")}
}
final class Surface:NSView{
    override var isFlipped:Bool{true}
    override func mouseDown(with event:NSEvent) {
        if quiet && !direct{app.terminate(nil);return}
        if scrollTest {
            // Match TouchOptions.tabletPointerMarker, without recording any location.
            let tagged=event.cgEvent?.getIntegerValueField(.eventSourceUserData)==0x505344544150
            write(tagged ? "MOUSE padside":"MOUSE unmarked")
            return
        }
        let ep=convert(event.locationInWindow,from:nil)
        write("MOUSE \((area.minX-displayRect.minX+ep.x)/w) \((displayRect.maxY-area.maxY+ep.y)/h)")
    }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
}
// Standard AppKit scrolling. No event synthesis here and no custom
// gesture recognizer or independent animation in this test.
final class ScrollRows:NSView {
    override var isFlipped:Bool { true }
    override var isOpaque:Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        NSColor(srgbRed:0.05,green:0.09,blue:0.16,alpha:1).setFill()
        dirtyRect.fill()
        for i in max(0,Int(dirtyRect.minY/69))...max(0,Int(dirtyRect.maxY/69)) {
            let y=CGFloat(i*69)
            let x=bounds.width/2-285
            NSColor(srgbRed:0.13,green:0.19,blue:0.27,alpha:1).setFill()
            NSBezierPath(roundedRect:NSRect(x:x,y:y+3,width:570,height:63),xRadius:9,yRadius:9).fill()
            NSColor.systemTeal.setFill()
            NSBezierPath(roundedRect:NSRect(x:x+18,y:y+27,width:10,height:10),xRadius:3,yRadius:3).fill()
            ("副屏  ·  系统列表滚动测试       \(i+1)" as NSString).draw(at:NSPoint(x:x+48,y:y+22),withAttributes:[.font:NSFont.systemFont(ofSize:15),.foregroundColor:NSColor.white])
            NSColor(srgbRed:0.26,green:0.38,blue:0.54,alpha:1).setFill()
            NSRect(x:x+345,y:y+29,width:CGFloat(70+(i*47)%130),height:7).fill()
        }
    }
}
let root=Surface(frame:CGRect(origin:.zero,size:area.size))
if direct && !scrollTest {
    root.allowedTouchTypes = .direct
    let monitor=Monitor(target:nil,action:nil)
    monitor.allowedTouchTypes = .direct
    root.addGestureRecognizer(monitor)
}
root.wantsLayer=true
let base=root.layer!
base.backgroundColor=NSColor(srgbRed:0.05,green:0.09,blue:0.16,alpha:1).cgColor
base.cornerRadius=quiet || menuTest ? 0:16
let label=CATextLayer()
label.contentsScale=2
label.string=direct && quiet ? "副屏触控往返检测  ·  约 10 秒":quiet ? "副屏显示延迟检测  ·  约 10 秒，轻点退出":menuTest ? "菜单栏精度检测  ·  请稍候":direct ? "副屏触点位置检测 · 请稍候" : "副屏延迟检测"
if motionTest{label.string="副屏连续滑动检测  ·  约 15 秒"}
if burstTest{label.string="副屏静止后滚动检测  ·  约 17 秒，轻点退出"}
if dragTest{label.string="副屏跟手检测  ·  约 15 秒"}
label.fontSize=13;label.alignmentMode = .center
label.foregroundColor=NSColor.white.cgColor
label.frame=CGRect(x:0,y:(area.height-19)/2,width:(direct || quiet) ? area.width:120,height:19)
base.addSublayer(label)
if menuTest {
    let bar=CALayer();bar.frame=CGRect(x:0,y:0,width:w,height:menuHeight);bar.backgroundColor=NSColor(srgbRed:0.10,green:0.16,blue:0.26,alpha:1).cgColor;base.addSublayer(bar)
    for i in 0..<15{
        let item=CALayer();item.frame=CGRect(x:w-28*CGFloat(i+1)+3,y:(menuHeight-22)/2,width:22,height:22);item.cornerRadius=7
        item.backgroundColor=(i%2==0 ? NSColor.systemMint:NSColor.systemIndigo).cgColor;bar.addSublayer(item)
    }
}
let ball=CALayer()
ball.bounds=CGRect(x:0,y:0,width:26,height:12);ball.cornerRadius=6
ball.backgroundColor=NSColor.systemMint.cgColor
ball.position=CGPoint(x:area.width-30,y:area.height/2)
base.addSublayer(ball)
let slider=CALayer()
if motionTest || burstTest {
    slider.bounds=CGRect(x:0,y:0,width:72,height:16)
    slider.position=CGPoint(x:area.width*0.25,y:area.height*0.61)
    slider.backgroundColor=NSColor.systemTeal.cgColor;slider.cornerRadius=8
    base.addSublayer(slider)
    let scan=CABasicAnimation(keyPath:"position.x")
    scan.fromValue=area.width*0.25;scan.toValue=area.width*0.75
    scan.duration=0.74;scan.autoreverses=true;scan.repeatCount = .infinity
    scan.timingFunction=CAMediaTimingFunction(name:.linear)
    scan.preferredFrameRateRange=CAFrameRateRange(minimum:144,maximum:144,preferred:144)
    if motionTest{slider.add(scan,forKey:"motion")}
}
var observer:NSObjectProtocol?
if scrollTest {
    let scroll=NSScrollView(frame:root.bounds)
    if wheelTest {
        _=NSEvent.addLocalMonitorForEvents(matching:.scrollWheel){ event in
            if event.window === panel {write("WHEEL \(now())")}
            return event
        }
    }
    scroll.borderType = .noBorder
    scroll.hasVerticalScroller=true
    scroll.autohidesScrollers=true
    scroll.drawsBackground=false
    let rows=ScrollRows(frame:NSRect(x:0,y:0,width:scroll.contentSize.width,height:69*280))
    rows.autoresizingMask = [.width]
    scroll.documentView=rows
    root.addSubview(scroll)
    scroll.contentView.scroll(to:NSPoint(x:0,y:9000))
    scroll.reflectScrolledClipView(scroll.contentView)
    scroll.contentView.postsBoundsChangedNotifications=true
    var last=scroll.contentView.bounds.origin.y
    observer=NotificationCenter.default.addObserver(forName:NSView.boundsDidChangeNotification,object:scroll.contentView,queue:.main){ _ in
        let y=scroll.contentView.bounds.origin.y
        if y != last {
            last=y
            write("ROW \(now()) \(y)")
        }
    }
}
panel.contentView=root
panel.isReleasedWhenClosed=false;panel.ignoresMouseEvents = !direct && !quiet
panel.hasShadow=false;panel.hidesOnDeactivate=false;panel.isOpaque=false;panel.backgroundColor = .clear
panel.level = (direct || quiet) ? .popUpMenu:.floating
panel.collectionBehavior=[.fullScreenAuxiliary,.moveToActiveSpace,.ignoresCycle]
panel.setFrame(area,display:true);panel.orderFrontRegardless()
var n=0
@MainActor func isSafe()->Bool {
    guard let screen=pad?.screen,panel.isVisible,panel.screen==screen,panel.isOnActiveSpace,panel.frame==area,
          panel.occlusionState.contains(.visible) else{return false}
    if direct{
        if !wheelTest {
            guard #available(macOS 27.0,*),screen.touchCapabilities.contains(.multiTouch) else{return false}
        }
        if scrollTest {
            for i in 0...64 {
                let q=CGPoint(x:displayRect.midX,y:displayRect.maxY-h*(0.24+CGFloat(i)/120))
                if NSWindow.windowNumber(at:q,belowWindowWithWindowNumber:0) != panel.windowNumber{return false}
            }
        }
        if menuTest {
            guard panel.frame==displayRect,screen.frame.maxY-screen.visibleFrame.maxY==menuHeight else{return false}
            for ix in stride(from:0.52,through:0.995,by:0.006) {
                for iy in [0.005,0.017,0.03] {
                    let q=CGPoint(x:displayRect.minX+w*ix,y:displayRect.maxY-h*iy)
                    if NSWindow.windowNumber(at:q,belowWindowWithWindowNumber:0) != panel.windowNumber{return false}
                }
            }
        }
        if wide {
            for px in [0.045,0.08,0.15,0.25,0.35,0.5,0.66,0.75,0.8,0.9,0.94,0.96] {
                for py in [0.08,0.1,0.15,0.49,0.5,0.80,0.86,0.90] {
                    let q=CGPoint(x:displayRect.minX+w*px,y:displayRect.maxY-h*py)
                    if NSWindow.windowNumber(at:q,belowWindowWithWindowNumber:0) != panel.windowNumber{return false}
                }
            }
        }
        for i in 0...60 {
            let q=CGPoint(x:displayRect.minX+w*(0.20+CGFloat(i)/100),y:displayRect.maxY-h*0.16)
            if NSWindow.windowNumber(at:q,belowWindowWithWindowNumber:0) != panel.windowNumber{return false}
        }
    }
    return true
}
@MainActor func pulse(){
    guard isSafe() else{exit(3)}
    n+=1
    CATransaction.begin();CATransaction.setDisableActions(true)
    ball.position=CGPoint(x:quiet ? area.width/2+(n%2==0 ? -32:32):area.width-(n%2==0 ? 30:84),y:area.height/2+(quiet ? 36:0))
    let t=now()
    CATransaction.commit();CATransaction.flush()
    write("PULSE \(n) \(t)")
}
@MainActor func burst(_ i:Int){
    guard isSafe() else{exit(3)}
    if i==6 { app.terminate(nil);return }
    // A real 144 Hz Core Animation transition separated by idle gaps.
    // No finger injection. Stop on click, sleep or display change.
    CATransaction.begin();CATransaction.setDisableActions(true)
    let next=CGPoint(x:area.width*(i % 2 == 0 ? 0.75:0.25),y:area.height*0.61)
    let slide=CABasicAnimation(keyPath:"position.x")
    slide.fromValue=slider.position.x;slide.toValue=next.x
    slide.timingFunction=CAMediaTimingFunction(name:.linear)
    slide.preferredFrameRateRange=CAFrameRateRange(minimum:144,maximum:144,preferred:144)
    slide.duration=1.50
    slider.position=next
    slider.add(slide,forKey:"motion")
    let t=now()
    CATransaction.commit();CATransaction.flush()
    write("BURST \(i) \(t)")
    DispatchQueue.main.asyncAfter(deadline:.now()+2.50){burst(i+1)}
}
@MainActor func schedule(){
    if n>=30 {DispatchQueue.main.asyncAfter(deadline:.now()+0.5){app.terminate(nil)};return}
    let jitter=Double((n*29)%107)/1000
    DispatchQueue.main.asyncAfter(deadline:.now()+0.270+jitter){pulse();schedule()}
}
// Optional scroll regression. Count samples inside the Pad, including
// momentum, without storing coordinates or installing a system event tap.
var pointerSamples=0, onTablet=0, pointerChanges=0
if scrollTest && CommandLine.arguments.contains("--watch-pointer") {
    guard let p=CGEvent(source:nil)?.location,!pad!.bounds.contains(p) else {
        fputs("Start the pointer on the Mac before measuring.\n",stderr);exit(5)
    }
    let tablet=pad!.bounds
    var lastPoint=p
    let timer=Timer(timeInterval:0.004,repeats:true){ _ in
        guard let p=CGEvent(source:nil)?.location else{return}
        pointerSamples+=1
        if lastPoint != p {pointerChanges+=1;lastPoint=p}
        if tablet.contains(p) {onTablet+=1}
    }
    RunLoop.main.add(timer,forMode:.common)
}
DispatchQueue.main.asyncAfter(deadline:.now()+0.5){
    guard isSafe() else{exit(4)}
    let extra=menuTest ? " \(menuHeight) \(h)" : ""
    write("READY \(pad!.id) \(now())\(extra)")
    if direct {
        DispatchQueue.global().async {
            while let command=readLine(){
                if command=="quit"{break}
                DispatchQueue.main.sync{
                    if pointerSamples>0 {
                        write("POINTER \(pointerSamples) \(onTablet) \(pointerChanges)")
                        pointerSamples=0;onTablet=0;pointerChanges=0
                    }
                    write((command=="check" && isSafe()) ? "SAFE":"STOP")
                }
            }
            DispatchQueue.main.async{app.terminate(nil)}
        }
    } else if burstTest { DispatchQueue.main.asyncAfter(deadline:.now()+1.20){burst(0)} }
    else {schedule()}
}
DispatchQueue.main.asyncAfter(deadline:.now()+(scrollTest ? 48:22)){app.terminate(nil)}
app.run()
