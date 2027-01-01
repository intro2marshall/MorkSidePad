import AppKit

private func padColor(_ hex:UInt32,_ opacity:CGFloat=1)->NSColor{
    NSColor(srgbRed:CGFloat(hex>>16&255)/255,green:CGFloat(hex>>8&255)/255,blue:CGFloat(hex&255)/255,alpha:opacity)
}
private struct PadPalette {
    let dark:Bool
    var text:NSColor {padColor(dark ? 0xf8f9fd:0x171b21)}
    var secondary:NSColor {padColor(dark ? 0xc8ced6:0x525e6e)}
    var ink:NSColor {padColor(dark ? 0x70e3b6:0x007649)}
    var key:NSColor {padColor(dark ? 0x464b54:0xfdfdfe)}
    var modifier:NSColor {padColor(dark ? 0x313741:0xbac1cb)}
    var accent:NSColor {padColor(dark ? 0x1672d5:0x0863cd)}
    var flash:NSColor {padColor(dark ? 0x5d7191:0xbfdafb)}
    var panel:NSColor {padColor(dark ? 0x252932:0xf6f8fc)}
    var selected:NSColor {padColor(dark ? 0x333c42:0xffffff)}
    var surface:NSColor {padColor(dark ? 0x1e2228:0xd5d9df)}
    var top:NSColor {padColor(dark ? 0x292d35:0xe6e9ee)}
}

/// This is an inert surface to the Mac mouse. The verified tablet release
/// path supplies all key actions; AppKit click synthesis must never type twice.
final class PadKeyboardView:NSView {
    private(set) var model:PadComposition
    private(set) var grid:PadKeyGrid
    private var flash:CGRect?
    private var flashSerial=0
    private var forcedDark:Bool?
    private var glyphs=[String:NSImage]()
    private var members=[NSAccessibilityElement]()
    private var scale:CGFloat {max(0.001,bounds.width/PadKeyGrid.w)}
    override var isFlipped:Bool {true}
    override var acceptsFirstResponder:Bool {false}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override var mouseDownCanMoveWindow:Bool {false}
    override func mouseDown(with event:NSEvent){}
    override func mouseUp(with event:NSEvent){}
    override func mouseDragged(with event:NSEvent){}
    override func rightMouseDown(with event:NSEvent){}
    override func rightMouseUp(with event:NSEvent){}
    override func scrollWheel(with event:NSEvent){}
    init(model:PadComposition,height:CGFloat,frame:CGRect,dark:Bool?=nil){
        self.model=model;self.grid=PadKeyGrid(model,height:height)
        forcedDark=dark
        super.init(frame:frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("MorkSidePad 触屏键盘")
        autoresizingMask=[.width,.height]
    }
    required init?(coder:NSCoder){fatalError("programmatic view")}
    @discardableResult
    func update(_ model:PadComposition,pressed:CGRect?=nil)->[CGRect] {
        var dirty=[CGRect]()
        func invalidate(_ displayRect:CGRect){
            dirty.append(displayRect)
            setNeedsDisplay(displayRect)
        }
        let previous=self.model
        let earlier=grid
        let oldFlash=flash
        self.model=model;grid=PadKeyGrid(model,height:grid.height)
        members.removeAll()
        flashSerial+=1;flash=pressed
        // A new composition or candidate changes the strip, not the entire
        // display. Keep the streamed board still except for affected keys.
        if previous.warning != model.warning || previous.reading != model.reading || previous.choices != model.choices ||
           previous.suggestions != model.suggestions ||
           previous.candidatePage != model.candidatePage || previous.expanded != model.expanded {
            invalidate(viewRect(CGRect(x:0,y:grid.stripTop-1,width:PadKeyGrid.w,height:grid.rowTop-grid.stripTop+2)))
        }
        let oldKeys=earlier.faces.filter{$0.rect.minY >= earlier.rowTop}
        let newKeys=grid.faces.filter{$0.rect.minY >= grid.rowTop}
        if oldKeys.count != newKeys.count || previous.page != model.page || previous.layout != model.layout ||
           previous.expanded != model.expanded || previous.shift != model.shift ||
           previous.emojiPage != model.emojiPage || previous.chinese != model.chinese {
            invalidate(viewRect(grid.deck))
        }else{
            if earlier.faces != grid.faces {
                for (old,next) in zip(oldKeys,newKeys) where old != next {
                    invalidate(viewRect(old.rect.union(next.rect)))
                }
            }
        }
        if let oldFlash {invalidate(viewRect(oldFlash))}
        if let pressed {
            invalidate(viewRect(pressed))
            let stamp=flashSerial
            DispatchQueue.main.asyncAfter(deadline:.now()+0.096){[weak self] in
                guard let self,flashSerial==stamp else{return}
                flash=nil;setNeedsDisplay(viewRect(pressed))
            }
        }
        return dirty
    }
    private func viewRect(_ r:CGRect)->CGRect{
        let sy=bounds.height/grid.height
        return CGRect(x:r.minX*scale,y:r.minY*sy,width:r.width*scale,height:r.height*sy)
    }
    override func accessibilityChildren()->[Any]?{
        guard let window else{return []}
        if !members.isEmpty {return members}
        members=grid.faces.map { face -> NSAccessibilityElement in
            let label=face.label == " " ? "空格" : face.label
            let frame=window.convertToScreen(convert(viewRect(face.rect),to:nil))
            let element=NSAccessibilityElement()
            element.setAccessibilityRole(.button)
            element.setAccessibilityFrame(frame)
            element.setAccessibilityLabel(label)
            element.setAccessibilityParent(self)
            element.setAccessibilityEnabled(true)
            return element
        }
        return members
    }
    private func plate(_ rect:CGRect,_ radius:CGFloat,_ color:NSColor) {
        color.setFill()
        NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
    }
    private func printKey(_ source:String,_ rect:CGRect,_ font:CGFloat,_ color:NSColor,
                          _ weight:NSFont.Weight = .regular,left:Bool=false) {
        guard !source.isEmpty else{return}
        let str=source as NSString
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:font,weight:weight),.foregroundColor:color]
        let size=str.size(withAttributes:attrs)
        let xp=left ? rect.minX:rect.midX-size.width/2
        if size.width<=rect.width+0.5 {
            str.draw(at:NSPoint(x:xp,y:rect.midY-size.height/2),withAttributes:attrs)
        }else{
            let line=NSMutableParagraphStyle()
            line.lineBreakMode = .byTruncatingTail
            line.alignment = left ? .left:.center
            var style=attrs;style[.paragraphStyle]=line
            str.draw(in:CGRect(x:rect.minX,y:rect.midY-size.height/2,width:rect.width,height:size.height+1),withAttributes:style)
        }
    }
    private func icon(_ name:String,rect:CGRect,size:CGFloat,color:NSColor,label:String) {
        if name=="face.smiling" {
            let radius=size*0.53
            let center=CGPoint(x:rect.midX,y:rect.midY)
            let edge=NSBezierPath(ovalIn:CGRect(x:center.x-radius,y:center.y-radius,width:2*radius,height:2*radius))
            color.setStroke();edge.lineWidth=2;edge.stroke()
            let eye=radius*0.13
            for offset:CGFloat in [-0.34,0.34] {
                plate(CGRect(x:center.x+radius*offset-eye,y:center.y-0.29*radius-eye,width:2*eye,height:2*eye),eye,color)
            }
            let grin=NSBezierPath()
            grin.move(to:CGPoint(x:center.x-radius*0.48,y:center.y+radius*0.16))
            grin.curve(to:CGPoint(x:center.x+radius*0.48,y:center.y+radius*0.16),
                       controlPoint1:CGPoint(x:center.x-radius*0.34,y:center.y+radius*0.61),
                       controlPoint2:CGPoint(x:center.x+radius*0.34,y:center.y+radius*0.61))
            grin.lineWidth=2;grin.lineCapStyle = .round;grin.stroke()
            return
        }
        let dims=name+"@"+String(Int(size*2))+"@"+color.description
        if glyphs[dims]==nil,let symbol=NSImage(systemSymbolName:name,accessibilityDescription:label) {
            let paint=NSImage.SymbolConfiguration(pointSize:size,weight:.regular)
                .applying(NSImage.SymbolConfiguration(paletteColors:[color]))
            glyphs[dims]=symbol.withSymbolConfiguration(paint)
        }
        guard let image=glyphs[dims] else{
            printKey(label,rect,17,color,.medium);return
        }
        let factor=min(1,rect.width/image.size.width,rect.height/image.size.height)
        let w=image.size.width*factor,h=image.size.height*factor
        image.draw(in:CGRect(x:rect.midX-w/2,y:rect.midY-h/2,width:w,height:h),
                   from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
    }
    private func drawFace(_ face:PadKeyFace,_ p:PadPalette){
        let pressed=face.rect==flash
        var r=face.rect
        let scale=min(1,grid.rowHeight/64)
        switch face.style {
        case .letter,.space,.modifier:
            r=r.insetBy(dx:3.6,dy:4.6*scale)
            let bg=face.style == .modifier ? p.modifier:p.key
            plate(r.offsetBy(dx:0,dy:pressed ? 0:1.6),9,padColor(0x0e1725,p.dark ? 0.45:0.23))
            let shifted=face.key == .shift && model.shift != .off
            plate(r,9,pressed ? p.flash:shifted ? p.selected:bg)
            if !face.icon.isEmpty {
                if face.style == .space {
                    let width:CGFloat=33
                    let shape=NSBezierPath()
                    shape.move(to:CGPoint(x:r.midX-width/2,y:r.midY-3))
                    shape.line(to:CGPoint(x:r.midX-width/2,y:r.midY+4))
                    shape.line(to:CGPoint(x:r.midX+width/2,y:r.midY+4))
                    shape.line(to:CGPoint(x:r.midX+width/2,y:r.midY-3))
                    shape.lineWidth=2.3;shape.lineJoinStyle = .round;shape.lineCapStyle = .round
                    p.secondary.setStroke();shape.stroke()
                }else{
                    icon(face.icon,rect:r.insetBy(dx:5,dy:4),size:23*scale,color:shifted ? p.accent:p.text,label:face.label)
                }
            }else if face.key == .language {
                let a=r.midX,b=r.midY
                printKey(model.chinese ? "中":"英",CGRect(x:a-24,y:b-19,width:28,height:26),18,p.text,.semibold)
                printKey(model.chinese ? "英":"中",CGRect(x:a-3,y:b-3,width:28,height:26),15,p.secondary,.medium)
                printKey("⇄",CGRect(x:a+3,y:b-20,width:19,height:19),12,p.secondary,.medium)
            }else{
                let hint=face.hint
                if !hint.isEmpty {
                    printKey(hint,CGRect(x:r.minX,y:r.minY+1,width:r.width,height:14*scale),12*scale,p.secondary,.medium)
                }
                let compact=face.label.count>1
                let point:CGFloat=compact ? (face.label.count>3 ? 18:22) : (model.page == .emoji ? 29:27)
                printKey(face.label,r.insetBy(dx:3,dy:0).offsetBy(dx:0,dy:hint.isEmpty ? 0:4.5*scale),point*scale,p.text,compact ? .medium:.regular)
            }
        case .item,.selected:
            let header=r.minY<grid.rowTop
            if header {
                r.origin.y+=17*scale;r.size.height-=17*scale
            }
            let active=face.style == .selected
            if active || pressed {plate(r.insetBy(dx:3,dy:5),10,pressed ? p.flash:p.selected)}
            printKey(face.label,r.insetBy(dx:7,dy:1),min(23,22*scale+1),active ? p.ink:p.text,active ? .medium:.regular)
        case .tool,.toggle:
            if pressed {plate(r.insetBy(dx:3,dy:7),12,p.flash)}
            if face.style == .toggle{
                icon(face.icon,rect:CGRect(x:r.minX+4,y:r.midY-17,width:39,height:34),size:20,color:p.secondary,label:face.label)
                printKey(face.label,CGRect(x:r.minX+45,y:r.midY-16,width:r.width-50,height:32),17,p.text,.medium)
            }else if !face.icon.isEmpty {
                icon(face.icon,rect:r,size:face.key == .cancel ? 21:18,color:p.secondary,label:face.label)
            }else{printKey(face.label,r,23,p.text,.medium)}
        }
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let cg=NSGraphicsContext.current?.cgContext else{return}
        cg.saveGState();defer{cg.restoreGState()}
        cg.scaleBy(x:scale,y:bounds.height/grid.height)
        let dark=forcedDark ?? (effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua)
        let p=PadPalette(dark:dark)
        let update=CGRect(x:dirtyRect.minX/scale,y:dirtyRect.minY*grid.height/bounds.height,
                          width:dirtyRect.width/scale,height:dirtyRect.height*grid.height/bounds.height)
        if update.intersects(grid.deck) {
            NSGradient(starting:p.top,ending:p.surface)?.draw(in:grid.deck,angle:90)
        }
        if !model.warning.isEmpty && model.raw.isEmpty && update.minY<grid.rowTop {
            printKey(model.warning,CGRect(x:25,y:0,width:1100,height:grid.rowTop),18,padColor(dark ? 0xffb795:0xa33900),.medium)
        }
        if !model.raw.isEmpty && update.minY<grid.rowTop {
            printKey(model.warning.isEmpty ? model.reading:model.warning,CGRect(x:42,y:grid.stripTop+1,width:926,height:18),15,p.secondary,.medium,left:true)
            plate(CGRect(x:1050,y:grid.stripTop+22,width:1,height:28),0.5,p.secondary.withAlphaComponent(0.20))
            if model.expanded {
                printKey("\(min(grid.pages,model.candidatePage+1)) / \(grid.pages)",CGRect(x:875,y:grid.stripTop+8,width:95,height:44),16,p.secondary,.medium)
            }
        }
        for face in grid.faces where update.intersects(face.rect) {
            if !model.warning.isEmpty && model.raw.isEmpty && face.rect.minY<grid.rowTop {continue}
            drawFace(face,p)
        }
    }
}
