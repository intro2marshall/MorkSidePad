import AppKit
import ApplicationServices
import CoreGraphics

/// Ordinary, nonactivating panels. They never become key, watch other apps,
/// install event taps, store screen content or require a native digitizer.
final class TouchOverlay:NSObject {
    static let shared=TouchOverlay()
    private var halo:NSPanel?
    private var ring:CAShapeLayer?
    private var holding:NSPanel?
    private var generation=0
    private var palette:NSPanel?
    private var group:TouchTargets.WindowButtons?
    private var paletteTicket=0
    private var activeDisplay:CGDirectDisplayID=0
    private var frame=CGRect.zero
    private override init(){super.init()}
    static func valid(_ id:CGDirectDisplayID,_ frame:CGRect)->Bool{
        if let source=PadMirror.target(id){return CGDisplayBounds(source)==frame}
        return id != 0 && CGDisplayIsActive(id) != 0 && CGDisplayIsBuiltin(id)==0 && CGDisplayIsMain(id)==0 &&
        CGDisplayIsInMirrorSet(id)==0 && CGDisplayVendorNumber(id)==0x4d45 && CGDisplayModelNumber(id)==0x0606 &&
        CGDisplaySerialNumber(id)==0x06060307 && CGDisplayBounds(id)==frame
    }
    private func screen(_ id:CGDirectDisplayID,_ frame:CGRect)->NSScreen?{
        guard Self.valid(id,frame) else{return nil}
        let id=PadMirror.target(id) ?? id
        return NSScreen.screens.first{ screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id && screen.frame.size==frame.size
        }
    }
    private func panel(_ rect:CGRect,passThrough:Bool)->NSPanel{
        let p=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.setFrame(rect,display:false)
        p.isReleasedWhenClosed=false
        p.level = .floating
        p.becomesKeyOnlyIfNeeded=true
        p.isFloatingPanel=true
        p.hidesOnDeactivate=false
        p.hasShadow = !passThrough
        p.isOpaque=false;p.backgroundColor = .clear
        p.ignoresMouseEvents=passThrough
        p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        return p
    }
    func down(_ p:CGPoint,on id:CGDirectDisplayID,area:CGRect,feedback:Bool){
        hideHint()
        guard let s=screen(id,area),area.contains(p) else{dismiss();return}
        let local=CGPoint(x:s.frame.minX+p.x-area.minX,y:s.frame.maxY-(p.y-area.minY))
        if let palette,palette.isVisible {
            if activeDisplay==id && frame==area && palette.frame.contains(local) {
                // Keep the controls visible through the second touch.
                timeout()
                return
            }
            hideButtons()
        }
        guard feedback else{return}
        generation+=1
        let ticket=generation
        let radius=max(13,27*max(area.width,area.height)/2880)
        let size=ceil(radius*3.4)
        // Keep the entire transparent panel on the tablet, including at seams.
        let x=min(s.frame.maxX-size,max(s.frame.minX,local.x-size*0.5))
        let y=min(s.frame.maxY-size,max(s.frame.minY,local.y-size*0.5))
        let bounds=CGRect(x:x,y:y,width:size,height:size)
        if halo==nil {
            let h=panel(bounds,passThrough:true)
            let view=NSView(frame:CGRect(origin:.zero,size:bounds.size))
            view.wantsLayer=true
            let ink=CAShapeLayer()
            ink.fillColor=NSColor.systemBlue.withAlphaComponent(0.17).cgColor
            ink.strokeColor=NSColor.white.withAlphaComponent(0.97).cgColor
            ink.shadowOpacity=0.85;ink.shadowColor=NSColor.systemBlue.cgColor
            ink.shadowRadius=2;ink.shadowOffset = .zero
            view.layer?.addSublayer(ink)
            h.contentView=view
            halo=h;ring=ink
        }
        guard let halo,let ring else{return}
        halo.setFrame(bounds,display:false)
        CATransaction.begin();CATransaction.setDisableActions(true)
        ring.removeAllAnimations()
        ring.bounds=CGRect(x:0,y:0,width:radius*2,height:radius*2)
        ring.position=CGPoint(x:local.x-bounds.minX,y:local.y-bounds.minY)
        ring.path=CGPath(ellipseIn:ring.bounds,transform:nil)
        ring.lineWidth=max(1.5,radius/9)
        ring.opacity=0
        CATransaction.commit()
        let expand=CABasicAnimation(keyPath:"transform.scale")
        expand.fromValue=0.62;expand.toValue=1.16
        let fade=CABasicAnimation(keyPath:"opacity")
        fade.fromValue=1.0;fade.toValue=0.0
        let effect=CAAnimationGroup()
        effect.animations=[expand,fade];effect.duration=0.22
        effect.timingFunction=CAMediaTimingFunction(name:.easeOut)
        ring.add(effect,forKey:"contact")
        halo.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25){ [weak self] in
            guard let self,self.generation==ticket else{return}
            self.halo?.orderOut(nil)
        }
    }
    // A ring starts when a hold is long enough to drag. Moving away cancels it.
    // It never accepts input and never crosses onto the built-in display.
    func progress(_ p:CGPoint,on id:CGDirectDisplayID,area:CGRect,duration:Double) {
        finishHold()
        guard let s=screen(id,area),area.contains(p),duration>0 else{return}
        let local=CGPoint(x:s.frame.minX+p.x-area.minX,y:s.frame.maxY-(p.y-area.minY))
        if let palette,palette.isVisible,palette.frame.contains(local) {return}
        let radius=max(19,39*max(area.width,area.height)/2880)
        let length=ceil(2*radius+12)
        let x=min(s.frame.maxX-length,max(s.frame.minX,local.x-length/2))
        let y=min(s.frame.maxY-length,max(s.frame.minY,local.y-length/2))
        let rect=CGRect(x:x,y:y,width:length,height:length)
        let h=panel(rect,passThrough:true)
        let view=NSView(frame:CGRect(origin:.zero,size:rect.size))
        view.wantsLayer=true
        view.layer?.masksToBounds=true
        let path=CGMutablePath()
        path.addArc(center:CGPoint(x:local.x-x,y:local.y-y),radius:radius,startAngle:.pi/2,endAngle:-1.5 * .pi,clockwise:true)
        let base=CAShapeLayer()
        base.path=path;base.fillColor=nil
        base.lineWidth=max(4,radius/6)
        base.strokeColor=NSColor.black.withAlphaComponent(0.34).cgColor
        let indicator=CAShapeLayer()
        indicator.path=path;indicator.fillColor=nil
        indicator.lineWidth=base.lineWidth-1.5
        indicator.lineCap = .round
        indicator.strokeColor=NSColor.white.cgColor
        let fill=CABasicAnimation(keyPath:"strokeEnd")
        fill.fromValue=0.0;fill.toValue=1.0;fill.duration=duration
        fill.timingFunction=CAMediaTimingFunction(name:.linear)
        view.layer?.addSublayer(base)
        view.layer?.addSublayer(indicator)
        h.contentView=view
        guard h.screen==s else{return}
        holding=h;h.orderFrontRegardless()
        indicator.add(fill,forKey:"hold")
        DispatchQueue.main.asyncAfter(deadline:.now()+duration+0.04){ [weak self,weak h] in
            if let h,self?.holding===h {self?.finishHold()}
        }
    }
    func finishHold(){
        holding?.orderOut(nil);holding=nil
    }
    func show(_ controls:TouchTargets.WindowButtons,on id:CGDirectDisplayID,area:CGRect){
        guard let s=screen(id,area),area.contains(controls.origin) else{return}
        hideButtons()
        let scale=max(0.89,min(1.35,max(area.width,area.height)/1920))
        let pad=(10*scale).rounded(),width=(85*scale).rounded(),height=(82*scale).rounded()
        let showTiles=controls.tiles.count==2
        let extra:CGFloat=showTiles ? (58*scale).rounded():0
        let slot=CGSize(width:2*pad+width*3,height:height+pad*2+extra)
        let x=max(s.visibleFrame.minX+5,min(s.visibleFrame.maxX-slot.width-5,s.frame.minX+controls.origin.x-area.minX-52*scale))
        let centerY=s.frame.maxY-(controls.origin.y-area.minY)
        let desired=centerY-27*scale-slot.height
        let y=desired<s.visibleFrame.minY ? centerY+27*scale:desired
        let rect=CGRect(x:x.rounded(),y:y.rounded(),width:slot.width,height:slot.height)
        guard s.frame.contains(rect) else{return}
        let win=panel(rect,passThrough:false)
        let root=NSVisualEffectView(frame:CGRect(origin:.zero,size:slot))
        root.material = .popover
        root.blendingMode = .behindWindow
        root.state = .active
        root.wantsLayer=true
        root.layer?.cornerRadius=22*scale
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds=true
        root.layer?.borderWidth=1
        root.layer?.borderColor=NSColor.white.withAlphaComponent(0.22).cgColor
        let names=["关闭","最小化",controls.fullScreen ? "全屏":"缩放"]
        let symbols=["xmark.circle.fill","minus.circle.fill","arrow.up.left.and.arrow.down.right.circle.fill"]
        let colors:[NSColor]=[.systemRed,.systemYellow,.systemGreen]
        for i in 0..<3 {
            let button=NSButton(title:names[i],target:self,action:#selector(selectButton(_:)))
            button.tag=i;button.isBordered=false;button.focusRingType = .none
            button.setButtonType(.momentaryChange)
            button.frame=CGRect(x:pad+CGFloat(i)*width,y:pad+extra,width:width,height:height)
            let config=NSImage.SymbolConfiguration(pointSize:39*scale,weight:.medium)
                .applying(NSImage.SymbolConfiguration(paletteColors:[.black.withAlphaComponent(0.68),colors[i]]))
            button.image=NSImage(systemSymbolName:symbols[i],accessibilityDescription:names[i])?.withSymbolConfiguration(config)
            button.imagePosition = .imageAbove
            button.font=NSFont.systemFont(ofSize:14*scale,weight:.medium)
            button.isEnabled=controls.buttons[i] != nil
            button.setAccessibilityLabel(names[i])
            root.addSubview(button)
        }
        if showTiles {
            let separator=NSBox(frame:NSRect(x:pad,y:pad+extra-6*scale,width:slot.width-pad*2,height:1))
            separator.boxType = .separator
            root.addSubview(separator)
            for i in 0..<2 {
                let name=i==0 ? "左半屏":"右半屏"
                let icon=i==0 ? "rectangle.lefthalf.inset.filled":"rectangle.righthalf.inset.filled"
                let button=NSButton(title:name,target:self,action:#selector(selectButton(_:)))
                let span=(width*3-6*scale)/2
                button.tag=i+3
                button.frame=CGRect(x:pad+CGFloat(i)*(span+6*scale),y:pad,width:span,height:extra-12*scale)
                button.font=NSFont.systemFont(ofSize:14*scale,weight:.medium)
                button.isBordered=false
                button.focusRingType = .none
                button.setButtonType(.momentaryChange)
                button.image=NSImage(systemSymbolName:icon,accessibilityDescription:name)?.withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize:18*scale,weight:.medium))
                button.imagePosition = .imageLeading
                button.setAccessibilityLabel(name)
                button.isEnabled=controls.tiles[i] != nil
                root.addSubview(button)
            }
        }
        win.contentView=root
        guard win.screen==s else{return}
        palette=win;group=controls;activeDisplay=id;frame=area
        win.orderFrontRegardless()
        timeout()
    }
    private func timeout(){
        paletteTicket+=1
        let ticket=paletteTicket
        DispatchQueue.main.asyncAfter(deadline:.now()+3.4) { [weak self] in
            guard let self,self.paletteTicket==ticket else{return}
            self.hideButtons()
        }
    }
    @objc private func selectButton(_ sender:NSButton){
        guard let group,let palette,sender.window===palette,palette.isVisible,Self.valid(activeDisplay,frame) else {hideButtons();return}
        let selected=sender.tag
        let id=activeDisplay,b=frame
        hideButtons()
        // User explicitly chose one of the large buttons. Recheck that the
        // very same button in the same window is still visible before acting.
        DispatchQueue.global(qos:.userInitiated).async {
            guard Self.valid(id,b) else{return}
            _=TouchTargets.perform(group,at:selected,in:b)
        }
    }
    private func hideButtons(){
        paletteTicket+=1
        palette?.orderOut(nil)
        palette=nil;group=nil;activeDisplay=0
    }
    // A short-lived, pass-through hint. An unsupported pinch must not feel like
    // a broken touch connection or change the front document on the other display.
    private var explanation:NSPanel?
    private func hideHint(){
        explanation?.orderOut(nil)
        explanation=nil
    }
    func explain(_ message:String,on id:CGDirectDisplayID,area:CGRect) {
        guard let screen=screen(id,area) else{return}
        hideHint()
        let label=NSTextField(labelWithString:message)
        label.font=NSFont.systemFont(ofSize:15,weight:.medium)
        label.alignment = .center
        label.textColor = .white
        label.sizeToFit()
        let width=ceil(label.frame.width)+42.0
        let rect=CGRect(x:(screen.frame.midX-width/2).rounded(),y:screen.visibleFrame.minY+55,width:width,height:46)
        guard screen.frame.contains(rect) else{return}
        let w=panel(rect,passThrough:true)
        w.setAccessibilityElement(false)
        let view=NSView(frame:NSRect(origin:.zero,size:rect.size))
        view.wantsLayer=true
        view.layer?.backgroundColor=NSColor.black.withAlphaComponent(0.76).cgColor
        view.layer?.cornerRadius=23
        label.setFrameOrigin(CGPoint(x:21,y:round((rect.height-label.frame.height)/2)))
        view.addSubview(label)
        w.contentView=view
        guard w.screen==screen else{return}
        explanation=w
        w.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline:.now()+1.25){[weak self,weak w] in
            if let w,self?.explanation===w {self?.hideHint()}
        }
    }
    func dismiss(){
        hideHint()
        finishHold()
        generation+=1
        halo?.orderOut(nil)
        hideButtons()
    }
}
