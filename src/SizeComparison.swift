import AppKit
import CoreGraphics

// Use exactly the same view and font sizes on both screens. AppKit handles
// backing pixels. No screenshots or changes to the user's display preferences.
final class SizeSample:NSView {
    static let size=NSSize(width:256,height:112)
    let artwork:NSImage
    init(artwork:NSImage) {
        self.artwork=artwork
        super.init(frame:NSRect(origin:.zero,size:Self.size))
    }
    required init?(coder:NSCoder){fatalError("Programmatic only")}
    override func draw(_ dirtyRect:NSRect) {
        NSColor(srgbRed:0.07,green:0.10,blue:0.16,alpha:1).setFill()
        NSBezierPath(roundedRect:bounds,xRadius:21,yRadius:21).fill()
        artwork.draw(in:NSRect(x:13,y:24,width:64,height:64),from:.zero,operation:.sourceOver,fraction:1)
        func text(_ label:String,x:CGFloat,y:CGFloat,font:NSFont,color:NSColor) {
            (label as NSString).draw(at:NSPoint(x:x,y:y),withAttributes:[.font:font,.foregroundColor:color])
        }
        let mint=NSColor(srgbRed:0.36,green:0.92,blue:0.83,alpha:1)
        text("Aa  你好",x:88,y:63,font:.systemFont(ofSize:23,weight:.semibold),color:.white)
        text("图标 64 点  ·  文字 12 点",x:88,y:41,font:.systemFont(ofSize:12),color:.white)
        mint.setFill()
        NSBezierPath(roundedRect:NSRect(x:88,y:24,width:100,height:4),xRadius:2,yRadius:2).fill()
        text("100 点",x:197,y:18,font:.monospacedDigitSystemFont(ofSize:12,weight:.medium),color:mint)
    }
}

final class SizeComparison {
    static let shared=SizeComparison()
    private var panels=[NSPanel]()
    private var dismiss:DispatchWorkItem?
    func hide(){
        dismiss?.cancel()
        dismiss=nil
        panels.forEach{$0.orderOut(nil)}
        panels.removeAll()
    }
    @discardableResult func show(pad:CGDirectDisplayID,artwork:NSImage)->Bool {
        hide()
        func screen(_ id:CGDirectDisplayID)->NSScreen? {
            NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id }
        }
        guard let main=DisplaySizing.referenceDisplay(),pad != main,let a=screen(main),let b=screen(pad) else{return false}
        let w=SizeSample.size.width,h=SizeSample.size.height
        let horizontal=(b.frame.minX>=a.frame.maxX-1 || a.frame.minX>=b.frame.maxX-1)
        let commonX=(max(a.visibleFrame.minX,b.visibleFrame.minX)+min(a.visibleFrame.maxX,b.visibleFrame.maxX))/2
        let commonY=(max(a.visibleFrame.minY,b.visibleFrame.minY)+min(a.visibleFrame.maxY,b.visibleFrame.maxY))/2
        for (here,there) in [(a,b),(b,a)] {
            let frame=here.visibleFrame,margin:CGFloat=22
            guard frame.width>w+margin*2,frame.height>h+margin*2 else {hide();return false}
            let x=horizontal ? (here.frame.midX<there.frame.midX ? frame.maxX-w-margin:frame.minX+margin):commonX-w/2
            let y=horizontal ? commonY-h/2:(here.frame.midY<there.frame.midY ? frame.maxY-h-margin:frame.minY+margin)
            let rect=CGRect(x:max(frame.minX+margin,min(frame.maxX-w-margin,x)).rounded(),
                            y:max(frame.minY+margin,min(frame.maxY-h-margin,y)).rounded(),width:w,height:h)
            let panel=NSPanel(contentRect:rect,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
            panel.setFrame(rect,display:false)
            panel.hidesOnDeactivate=false
            panel.isReleasedWhenClosed=false
            panel.isOpaque=false
            panel.ignoresMouseEvents=true
            panel.backgroundColor = .clear
            panel.level = .floating
            panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            panel.hasShadow=true
            panel.title="文字与图标对比"
            panel.contentView=SizeSample(artwork:artwork)
            panels.append(panel)
        }
        for panel in panels {panel.orderFrontRegardless()}
        let work=DispatchWorkItem{[weak self] in self?.hide()}
        dismiss=work
        DispatchQueue.main.asyncAfter(deadline:.now()+7,execute:work)
        return true
    }
}
