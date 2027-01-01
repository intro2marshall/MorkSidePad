import AppKit

private final class DirectContactObserver:NSGestureRecognizer {
    private func read(_ event:NSEvent,began:Bool=false,cancelled:Bool=false){
        guard let plane=view as? ProofSurface,plane.bounds.width>0,plane.bounds.height>0 else{return}
        let touches=event.touches(matching:.touching,in:plane).filter{$0.type == .direct && !$0.isResting}
        let points=touches.map { contact in
            let p=contact.location(in:plane)
            return CGPoint(x:p.x/plane.bounds.width,y:p.y/plane.bounds.height)
        }
        plane.changed(points,began:began,cancelled:cancelled)
    }
    override func touchesBegan(with event:NSEvent){read(event,began:true)}
    override func touchesMoved(with event:NSEvent){read(event)}
    override func touchesEnded(with event:NSEvent){read(event)}
    override func touchesCancelled(with event:NSEvent){read(event,cancelled:true)}
    override func canPrevent(_ preventedGestureRecognizer:NSGestureRecognizer)->Bool{false}
    override func canBePrevented(by preventingGestureRecognizer:NSGestureRecognizer)->Bool{false}
}

private final class ProofSurface:NSView {
    override var isFlipped:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    private var fingers=[CGPoint]()
    private(set) var proof=TouchProof()
    var acknowledged=false{didSet{if oldValue != acknowledged{needsDisplay=true}}}
    var onStep:((Int)->Void)?
    override init(frame frameRect:NSRect){
        super.init(frame:frameRect)
        if frameRect.height>0 {proof.aspect=frameRect.width/frameRect.height}
        allowedTouchTypes = .direct
        let watcher=DirectContactObserver(target:nil,action:nil)
        watcher.allowedTouchTypes = .direct
        addGestureRecognizer(watcher)
        setAccessibilityLabel("MorkSidePad 系统触控测试")
    }
    required init?(coder:NSCoder){nil}
    func changed(_ fingers:[CGPoint],began:Bool,cancelled:Bool){
        guard acknowledged else{return}
        let prior=proof.step
        proof.receive(fingers,began:began,cancelled:cancelled)
        self.fingers=cancelled ? []:fingers
        if prior != proof.step {onStep?(proof.step)}
        needsDisplay=true
    }
    override func draw(_ rect:NSRect){
        let w=bounds.width,h=bounds.height
        let tint=NSColor(srgbRed:0.38,green:0.86,blue:0.84,alpha:1)
        let night=NSColor(srgbRed:0.045,green:0.083,blue:0.14,alpha:1)
        night.setFill();bounds.fill()
        func label(_ s:String,_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight,_ color:NSColor){
            let words=NSAttributedString(string:s,attributes:[.foregroundColor:color,.font:NSFont.systemFont(ofSize:size,weight:weight)])
            words.draw(at:CGPoint(x:round((w-words.size().width)/2),y:round(h*y-words.size().height/2)))
        }
        func dot(_ q:CGPoint,_ r:CGFloat,_ c:NSColor,stroke:Bool=false){
            let shape=NSBezierPath(ovalIn:NSRect(x:w*q.x-r,y:h*q.y-r,width:2*r,height:2*r))
            if stroke{c.setStroke();shape.lineWidth=2.2;shape.stroke()}else{c.setFill();shape.fill()}
        }
        let title=acknowledged ? proof.instruction:"正在验证副屏连接…"
        label(proof.complete ? "系统已收到两根手指的独立轨迹":"系统触控测试    \(min(3,proof.step+1)) / 3",0.145,15,.medium,tint)
        label(title,0.219,30,.semibold,.white)
        let box=NSRect(x:w*0.33,y:h*0.32,width:w*0.34,height:h*0.36)
        let surface=NSBezierPath(roundedRect:box,xRadius:26,yRadius:26)
        NSColor.white.withAlphaComponent(0.045).setFill();surface.fill()
        NSColor.white.withAlphaComponent(0.16).setStroke();surface.lineWidth=1;surface.stroke()
        if proof.complete {
            dot(CGPoint(x:0.5,y:0.5),40,tint)
            label("✓",0.5,44,.semibold,night)
        }else if acknowledged{
            let marks=proof.step<2 ? [TouchProof.marks[proof.step]]:[CGPoint(x:0.45,y:0.5),CGPoint(x:0.55,y:0.5)]
            for m in marks {
                dot(m,35,tint.withAlphaComponent(0.14));dot(m,26,tint,stroke:true);dot(m,9,tint)
            }
            if proof.step==2 {label("←                         →",0.618,19,.medium,tint)}
            for m in fingers{dot(m,15,.white.withAlphaComponent(0.83))}
        }
        label(proof.complete ? "只有点击「本次启用」后，全屏触控才会开始。":"测试时只接收框内的手指。鼠标和触控板不能通过测试。",0.788,16,.regular,NSColor.white.withAlphaComponent(0.83))
        label("在 Mac 的「MorkSidePad → 触控」中可随时结束",0.849,14,.regular,NSColor.white.withAlphaComponent(0.60))
    }
}

final class ProofPanel {
    private let panel:NSPanel
    private let surface:ProofSurface
    init(screen:NSScreen,step:@escaping (Int)->Void){
        let rect=screen.frame
        panel=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        surface=ProofSurface(frame:NSRect(origin:.zero,size:rect.size))
        surface.onStep=step
        panel.contentView=surface
        panel.isReleasedWhenClosed=false
        panel.hasShadow=false;panel.hidesOnDeactivate=false
        panel.title="MorkSidePad 系统触控测试"
        panel.level = .popUpMenu
        panel.collectionBehavior=[.fullScreenAuxiliary,.moveToActiveSpace,.ignoresCycle]
        panel.setFrame(rect,display:true)
        panel.orderFrontRegardless()
    }
    func confirm(){surface.acknowledged=true}
    func visible(on screen:NSScreen)->Bool{
        guard panel.isVisible,panel.isOnActiveSpace,panel.screen==screen,panel.frame.equalTo(screen.frame),
              panel.occlusionState.contains(.visible) else{return false}
        // Verify the whole test zone against higher windows, including
        // partial covers between the two targets. No image or title is read.
        guard let display=(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
              let windows=CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow,.excludeDesktopElements],CGWindowID(panel.windowNumber)) as? [[String:Any]] else{return false}
        let full=CGDisplayBounds(display)
        let zone=full.insetBy(dx:full.width*0.33,dy:full.height*0.32)
        var samples=TouchProof.marks+[CGPoint(x:0.5,y:0.5)]
        for row in windows{
            guard (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0,
                  let dict=row[kCGWindowBounds as String] as? [String:Any],let box=CGRect(dictionaryRepresentation:dict as CFDictionary) else{continue}
            // The system may have a transparent, click-through compositor
            // layer covering an entire display. Check actual input ownership.
            let overlap=zone.intersection(box)
            if !overlap.isEmpty {
                samples.append(CGPoint(x:(overlap.midX-full.minX)/full.width,y:(overlap.midY-full.minY)/full.height))
            }
        }
        for p in samples {
            let q=panel.convertPoint(toScreen:surface.convert(CGPoint(x:p.x*surface.bounds.width,y:p.y*surface.bounds.height),to:nil))
            if NSWindow.windowNumber(at:q,belowWindowWithWindowNumber:0) != panel.windowNumber{return false}
        }
        return true
    }
    func close(){panel.orderOut(nil);surface.onStep=nil}
}
