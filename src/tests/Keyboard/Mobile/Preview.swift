import AppKit

/// Render the actual AppKit surface into an isolated buffer. No screenshots,
/// padside connection, input injection, or window activation.
enum KeyPreview {
    static func png(_ state:PadComposition,_ dock:PadKeyboardDock,dark:Bool=false,
                    width:Int=1440,boardOnly:Bool=false)->Data {
        let bounds=CGRect(x:0,y:0,width:1152,height:boardOnly ? dock.height:720)
        let pixelHeight=Int((CGFloat(width)*bounds.height/bounds.width).rounded())
        let buffer=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:pixelHeight,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
            colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let g=NSGraphicsContext(bitmapImageRep:buffer)!.cgContext
        let view=PadKeyboardView(model:state,height:dock.height,
             frame:CGRect(x:0,y:0,width:1152,height:dock.height),dark:dark)
        NSGraphicsContext.saveGraphicsState()
        g.translateBy(x:0,y:CGFloat(pixelHeight))
        g.scaleBy(x:CGFloat(width)/1152,y:-CGFloat(pixelHeight)/bounds.height)
        NSGraphicsContext.current=NSGraphicsContext(cgContext:g,flipped:true)
        if !boardOnly {
            NSColor(srgbRed:0.073,green:0.109,blue:0.183,alpha:1).setFill();bounds.fill()
            let y:CGFloat=dock.top>200 ? 105:542
            let heading="padside     /     平板输入测试" as NSString
            heading.draw(at:CGPoint(x:277,y:y-57),withAttributes:[.font:NSFont.systemFont(ofSize:22,weight:.semibold),.foregroundColor:NSColor.white])
            let label="输入框 A" as NSString
            label.draw(at:CGPoint(x:277,y:y+9),withAttributes:[.font:NSFont.systemFont(ofSize:15),.foregroundColor:NSColor.white])
            let box=CGRect(x:277,y:y+48,width:598,height:68)
            NSColor.white.setFill();NSBezierPath(roundedRect:box,xRadius:6,yRadius:6).fill()
            NSColor.systemBlue.setFill();CGRect(x:296,y:y+67,width:2,height:28).fill()
            g.translateBy(x:0,y:dock.top)
        }
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        return buffer.representation(using:.png,properties:[:])!
    }
}
@main struct Preview {
    static func main() throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let dict=PadPinyin(url:root.appendingPathComponent("PadPinyin.sqlite"))!
        let dock=PadKeyboardDock(tapY:13000)
        var s=PadComposition(lexicon:dict)
        func save(_ label:String,_ pose:PadKeyboardDock?=nil,_ night:Bool=false,_ width:Int=1440)throws{
            try autoreleasepool{
                try KeyPreview.png(s,pose ?? dock,dark:night,width:width).write(to:root.appendingPathComponent(label+".png"))
            }
        }
        try save("split-idle")
        for c in "nihao"{_=s.apply(.character(String(c)))}
        try save("split-candidate")
        try save("split-dark",nil,true)
        try save("split-compact",PadKeyboardDock(tapY:32900),false,1152)
        _=s.apply(.choose(0));try save("split-suggestions");_=s.apply(.character("，"))
        for c in "wuxianfuping" {_=s.apply(.character(String(c)))}
        try save("split-reading")
        _=s.apply(.expand)
        try save("split-expanded")
        _=s.apply(.choose(0))
        _=s.apply(.layout);try save("full")
        _=s.apply(.layout)
        for c in "64426" {_=s.apply(.character(String(c)))}
        try save("nine")
        _=s.apply(.numbers);try save("numbers")
        _=s.apply(.symbols);try save("symbols")
        _=s.apply(.emoji);try save("emoji")
    }
}
