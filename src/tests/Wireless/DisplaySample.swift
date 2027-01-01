import AppKit
import QuartzCore

// A short-lived nonactivating test panel. It never reads other windows or
// screen contents. Its only input is an optional tap at its own center.
final class SampleView:NSView {
    var frameNumber=0, taps=0
    var duration=9.0
    var began=CACurrentMediaTime()
    var link:CADisplayLink?
    var target:CGDirectDisplayID=0
    var acceptsTestTap=false

    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func mouseDown(with event:NSEvent){
        let p=convert(event.locationInWindow,from:nil)
        guard acceptsTestTap,abs(p.x-bounds.midX)<80,abs(p.y-bounds.midY)<80 else{return}
        taps += 1;needsDisplay=true
        print("TEST TAP",taps);fflush(stdout)
    }

    @objc func step(_ source:CADisplayLink){
        guard let window,CGDisplayIsActive(target) != 0,CGDisplayIsInMirrorSet(target)==0,
              let n=window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,n.uint32Value==target else{
            print("STOP");fflush(stdout);NSApp.terminate(nil);return
        }
        if CACurrentMediaTime()-began>=duration {
            source.invalidate()
            print("DONE",frameNumber,taps,CACurrentMediaTime()-began);fflush(stdout)
            NSApp.terminate(nil)
        }
        frameNumber += 1
    }

    func safe(){
        guard let window,let screen=window.screen,acceptsTestTap else{print("STOP");fflush(stdout);return}
        // Check the actual hit-test target in AppKit coordinates. A
        // transparent, mouse-ignoring accessibility overlay can sit above it.
        guard window.isVisible,window.isOnActiveSpace,window.occlusionState.contains(.visible),
              let n=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,n.uint32Value==target else{
            print("STOP");fflush(stdout);return
        }
        for x in [-30,0,30]{
            for y in [-30,0,30]{
                let point=CGPoint(x:screen.frame.midX+CGFloat(x),y:screen.frame.midY+CGFloat(y))
                if NSWindow.windowNumber(at:point,belowWindowWithWindowNumber:0) != window.windowNumber {
                    print("STOP");fflush(stdout);return
                }
            }
        }
        print("SAFE")
        fflush(stdout)
    }

    func animate(){
        // Let the window server animate directly at display cadence. Rendering
        // a Swift chart on the app thread can make the test itself the limit.
        wantsLayer=true
        guard let root=layer else{return}
        root.masksToBounds=true
        let w=bounds.width,h=bounds.height
        // Request the same 144 fps source on every link, including AirPlay.
        let rate:Float=144
        let cadence=CAFrameRateRange(minimum:60,maximum:rate,preferred:rate)
        for i in 0..<28 {
            let k=Double(i)
            let bar=CALayer()
            bar.anchorPoint=CGPoint(x:0.5,y:0)
            bar.bounds=CGRect(x:0,y:0,width:w*0.023,height:h*0.46)
            bar.position=CGPoint(x:w*(0.073+k*0.0317),y:h*0.095)
            bar.cornerRadius=5
            bar.backgroundColor=NSColor(srgbRed:0.10,green:0.49+0.18*k/28,blue:0.99,alpha:0.85).cgColor
            let a=CAKeyframeAnimation(keyPath:"transform.scale.y")
            a.values=(0...180).map{j -> Double in
                let t=Double(j)*Double.pi*2/180
                return 0.55 + 0.26*sin(t*2+k/3.2) + 0.18*cos(t*3-k/2.8)
            }
            a.duration=3.7;a.repeatCount = .infinity
            a.preferredFrameRateRange=cadence
            root.addSublayer(bar);bar.add(a,forKey:"height")
        }
        let line=CALayer()
        line.backgroundColor=NSColor.white.cgColor
        line.frame=CGRect(x:0.06*w,y:0.085*h,width:3,height:0.5*h)
        let a=CABasicAnimation(keyPath:"transform.translation.x")
        a.fromValue=0;a.toValue=0.88*w;a.duration=1.75;a.autoreverses=true;a.repeatCount = .infinity
        a.preferredFrameRateRange=cadence
        root.addSublayer(line);line.add(a,forKey:"scan")
        needsDisplay=true
    }
    override func draw(_ rect:NSRect){
        let w=bounds.width,h=bounds.height
        NSColor(srgbRed:0.038,green:0.10,blue:0.20,alpha:1).setFill()
        bounds.fill()
        let title="padside   ·   画面传输测试" as NSString
        title.draw(at:NSPoint(x:w*0.06,y:h*0.78),withAttributes:[.font:NSFont.systemFont(ofSize:22,weight:.semibold),.foregroundColor:NSColor.white])
        let status=(taps>0 ? "已收到平板触控" : "测试结束后自动关闭") as NSString
        status.draw(at:NSPoint(x:w*0.06,y:h*0.695),withAttributes:[.font:NSFont.systemFont(ofSize:15),.foregroundColor:NSColor.lightGray])
        let count="\(Int(duration)) s" as NSString
        count.draw(at:NSPoint(x:w*0.82,y:h*0.75),withAttributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:20,weight:.medium),.foregroundColor:NSColor.white])
    }
}

@main struct DisplaySample {
    @MainActor static func main(){
        let sustained=CommandLine.arguments.contains("--sustained") && CommandLine.arguments.contains("--airplay")
        alarm(sustained ? 75:15)
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        let airplay=CommandLine.arguments.contains("--airplay")
        if airplay && CommandLine.arguments.contains("--tap"){exit(4)}
        guard let screen=NSScreen.screens.first(where:{ s in
             guard let n=s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else{return false}
             let i=n.uint32Value
             guard CGDisplayIsActive(i) != 0, CGDisplayIsInMirrorSet(i)==0, i != CGMainDisplayID() else{return false}
             if airplay{return CGDisplayVendorNumber(i)==1633775724 && CGDisplayModelNumber(i)==1634300528 && AirDisplay.current()?.id==i}
             return CGDisplayVendorNumber(i)==0x4D45 && CGDisplayModelNumber(i)==0x0606 && CGDisplaySerialNumber(i)==0x06060307
        }),let id=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else{exit(2)}
        let frame=screen.frame.insetBy(dx:screen.frame.width*0.14,dy:screen.frame.height*0.19)
        let panel=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.level = .floating
        panel.isReleasedWhenClosed=false
        panel.hidesOnDeactivate=false
        let view=SampleView(frame:NSRect(origin:.zero,size:frame.size))
        view.target=id.uint32Value
        if sustained{view.duration=60}
        view.acceptsTestTap=CommandLine.arguments.contains("--tap")
        panel.ignoresMouseEvents = !view.acceptsTestTap
        panel.contentView=view
        panel.orderFrontRegardless()
        guard panel.screen==screen else{exit(3)}
        view.animate()
        view.link=screen.displayLink(target:view,selector:#selector(SampleView.step(_:)))
        if airplay{view.link?.preferredFrameRateRange=CAFrameRateRange(minimum:60,maximum:144,preferred:144)}
        view.began=CACurrentMediaTime()
        view.link?.add(to:.main,forMode:.common)
        print("READY");fflush(stdout)
        if view.acceptsTestTap {
            DispatchQueue.global().async {
                while let line=readLine(){
                    if line=="check" {DispatchQueue.main.async{view.safe()}}
                }
            }
        }
        withExtendedLifetime(panel){app.run()}
    }
}
