import AppKit

/// Standalone, non-document target. Only receives events delivered to this view.
/// As in other apps, the two-finger commands are available in its own View menu.
final class PracticeSurface:NSView {
    private var offset=CGPoint.zero,dragStart=CGPoint.zero
    private var size=1.0,angle=0.0,scroll=0.0
    private var visited=Set<String>()
    private var last="轻点画布，试试触控"
    override var acceptsFirstResponder:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    private func mark(_ name:String,_ detail:String=""){
        last=name+detail
        visited.insert(name)
        setAccessibilityValue(last as NSString)
        needsDisplay=true
    }
    func reset(){
        visited.removeAll()
        last="轻点画布，试试触控"
        size=1;angle=0;scroll=0;offset = .zero
        needsDisplay=true
    }
    override func mouseDown(with event:NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        dragStart=CGPoint(x:p.x-offset.x,y:p.y-offset.y)
        mark(event.clickCount==2 ? "双击":"点按")
    }
    override func mouseDragged(with event:NSEvent){
        let p=convert(event.locationInWindow,from:nil)
        offset.x=min(203,max(-203,p.x-dragStart.x))
        offset.y=min(78,max(-78,p.y-dragStart.y))
        mark("拖放")
    }
    override func rightMouseDown(with event:NSEvent){mark("长按","  ·  右键菜单")}
    override func scrollWheel(with event:NSEvent){
        let horizontal=abs(event.scrollingDeltaX)>abs(event.scrollingDeltaY)
        let delta=horizontal ? event.scrollingDeltaX:event.scrollingDeltaY
        scroll+=delta
        mark("滚动",horizontal ? (delta<0 ? "  ←":"  →"):(delta<0 ? "  ↑":"  ↓"))
    }
    func zoom(_ value:Double){size=min(2.1,max(0.50,size*value));mark("缩放","  \(Int((size*100).rounded()))%")}
    func turn(_ value:Double){angle=(angle+value).truncatingRemainder(dividingBy:360);mark("旋转","  \(Int(angle))°")}
    override func draw(_ dirtyRect:NSRect){
        let area=bounds.insetBy(dx:1,dy:1)
        let shape=NSBezierPath(roundedRect:area,xRadius:24,yRadius:24)
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let start=NSColor(srgbRed:0.032,green:0.115,blue:0.227,alpha:1)
        let end=NSColor(srgbRed:0.045,green:0.29,blue:0.49,alpha:1)
        NSGradient(starting:start,ending:end)?.draw(in:area,angle:32)
        NSColor.white.withAlphaComponent(0.18).setFill()
        for x in stride(from:15.0,to:area.width,by:24){
            for y in stride(from:scroll.truncatingRemainder(dividingBy:24),to:area.height,by:24){
                NSBezierPath(ovalIn:NSRect(x:x,y:y,width:2,height:2)).fill()
            }
        }
        NSGraphicsContext.saveGraphicsState()
        let t=NSAffineTransform()
        t.translateX(by:bounds.midX+offset.x,yBy:bounds.midY+offset.y)
        t.rotate(byDegrees:CGFloat(-angle));t.scale(by:CGFloat(size));t.concat()
        PadArtwork.device.draw(in:NSRect(x:-58,y:-58,width:116,height:116))
        NSGraphicsContext.restoreGraphicsState()
        func text(_ label:String,rect:NSRect,point:CGFloat,color:NSColor){
            let style=NSMutableParagraphStyle()
            style.alignment = .center
            let attr:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:point,weight:.medium),.foregroundColor:color,.paragraphStyle:style]
            (label as NSString).draw(in:rect,withAttributes:attr)
        }
        text(last,rect:NSRect(x:12,y:bounds.height-52,width:bounds.width-24,height:32),point:21,color:.white)
        let tags=["点按","双击","滚动","拖放","长按","缩放","旋转"]
        let w=floor((bounds.width-52)/CGFloat(tags.count))
        for (i,title) in tags.enumerated(){
            let done=visited.contains(title)
            let r=NSRect(x:26+w*CGFloat(i)+3,y:21,width:w-6,height:30)
            (done ? NSColor(srgbRed:0.50,green:0.95,blue:0.85,alpha:1):NSColor.white.withAlphaComponent(0.13)).setFill()
            NSBezierPath(roundedRect:r,xRadius:15,yRadius:15).fill()
            text((done ? "✓ ":"")+title,rect:r.offsetBy(dx:0,dy:-6),point:13,color:done ? start:.white)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class PracticeWindow:NSObject,NSWindowDelegate,NSMenuItemValidation {
    let win:NSWindow
    private let pad=PracticeSurface(frame:NSRect(x:22,y:90,width:696,height:328))
    private let commands=NSMenuItem()
    private let hint=NSTextField(labelWithString:"")
    override init(){
        win=NSWindow(contentRect:NSRect(x:0,y:0,width:740,height:440),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        super.init()
        win.delegate=self
        win.isReleasedWhenClosed=false
        win.isRestorable=false
        win.tabbingMode = .disallowed
        win.title="MorkSidePad · 触控练习"
        guard let root=win.contentView else{return}
        pad.setAccessibilityElement(true)
        pad.setAccessibilityRole(.group)
        pad.setAccessibilityLabel("触控练习画布")
        root.addSubview(pad)
        hint.frame=NSRect(x:28,y:14,width:470,height:57)
        hint.font=NSFont.systemFont(ofSize:14)
        hint.maximumNumberOfLines=3
        hint.lineBreakMode = .byWordWrapping
        root.addSubview(hint)
        for (i,name) in ["重置","完成"].enumerated(){
            let button=NSButton(title:name,target:self,action:i==0 ? #selector(restart):#selector(close))
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.frame=NSRect(x:508+109*i,y:24,width:100,height:39)
            root.addSubview(button)
        }
        let menu=NSMenu(title:"显示")
        for (i,name) in ["放大","缩小","向左旋转","向右旋转"].enumerated() {
            let b=NSMenuItem(title:name,action:#selector(edit(_:)),keyEquivalent:"")
            b.target=self;b.tag=i
            menu.addItem(b)
        }
        commands.submenu=menu
    }
    func show(on screen:NSScreen,direct:Bool,enhanced:Bool) {
        let frame=screen.visibleFrame
        guard frame.width>=win.frame.width && frame.height>=win.frame.height else{return}
        hint.stringValue = direct ? "单指滑动，按住片刻再移动可拖动图标，长按测试右键。\n"+(enhanced ? "双指捏合可缩放，转动双指可旋转。":"用多点接收端可练习双指缩放和旋转。"):"单指点按或拖动，双指滑动滚动画布。\n在「直接触控」模式下可练习更多手势。"
        win.setFrameOrigin(NSPoint(x:round(frame.midX-win.frame.width/2),y:round(frame.midY-win.frame.height/2)))
        guard win.screen==screen else{return}
        if commands.menu==nil {NSApp.mainMenu?.addItem(commands)}
        pad.reset()
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(pad)
        NSApp.activate(ignoringOtherApps:true)
    }
    @objc func restart(){pad.reset()}
    func validateMenuItem(_ item:NSMenuItem)->Bool{win.isKeyWindow && win.isVisible}
    @objc func edit(_ sender:NSMenuItem){
        guard win.isKeyWindow && win.isVisible else{return}
        switch sender.tag {
        case 0:pad.zoom(1.14)
        case 1:pad.zoom(1/1.14)
        case 2:pad.turn(-90)
        case 3:pad.turn(90)
        default:break
        }
    }
    @objc func close(){if win.isVisible{win.performClose(nil)}}
    func windowWillClose(_ notification:Notification){commands.menu?.removeItem(commands)}
}
extension Coordinator {
    func showPractice(){
        guard phase == .ready,let id=screenID(),let s=NSScreen.screens.first(where:{
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id
        }) else{return}
        if practice==nil {practice=PracticeWindow()}
        practice?.show(on:s,direct:model.options.mode == .direct,enhanced:currentClient == .touch)
    }
}
