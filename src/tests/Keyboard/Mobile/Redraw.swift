import AppKit

/// Compare the exact same AppKit drawing routine after incremental repaints
/// with a clean full repaint. Render nowhere except the two test buffers.
private final class Pixels {
    let buffer:NSBitmapImageRep
    let context:CGContext
    let bounds:CGRect
    init(height:Int){
        bounds=CGRect(x:0,y:0,width:1152,height:height)
        buffer=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:2304,pixelsHigh:2*height,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
            bytesPerRow:0,bitsPerPixel:32)!
        context=NSGraphicsContext(bitmapImageRep:buffer)!.cgContext
        context.translateBy(x:0,y:CGFloat(2*height));context.scaleBy(x:2,y:-2)
    }
    func render(_ view:PadKeyboardView,_ rects:[CGRect]){
        NSGraphicsContext.saveGraphicsState()
        context.saveGState()
        NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:true)
        let damage=rects.map{$0.integral.intersection(bounds)}.filter{!$0.isEmpty}
        if !damage.isEmpty{
            context.clip(to:damage)
            context.clear(bounds)
            view.draw(damage.reduce(.null){$0.union($1)})
            context.flush()
        }
        context.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }
    func compare(_ other:Pixels)->Int{
        let len=buffer.bytesPerRow*buffer.pixelsHigh
        let a=buffer.bitmapData!,b=other.buffer.bitmapData!
        guard memcmp(a,b,len) != 0 else{return 0}
        var count=0,x=Int.max,X=0,y=Int.max,Y=0
        for i in 0..<len where abs(Int(a[i])-Int(b[i]))>3 {
            count+=1
            let col=i%buffer.bytesPerRow/8,row=i/buffer.bytesPerRow/2
            x=min(x,col);X=max(X,col);y=min(y,row);Y=max(Y,row)
        }
        if count>0 && ProcessInfo.processInfo.environment["SHOW_DAMAGE"]=="1"{print("region",x,X,y,Y)}
        return count
    }
}

@main struct Redraw {
    static func main(){
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let url=URL(fileURLWithPath:CommandLine.arguments[1])
        let keys:[PadKey]=Array("nihao").map{.character(String($0))} +
            [.expand,.next,.previous,.expand,.choose(0),.character("，"),.erase,.left,.right,
             .language,.shift,.character("p"),.numbers,.character("1"),.symbols,.character("@"),.emoji,.moreEmoji,
             .character("❤️"),.erase,.letters,.language,.layout,.layout,.character("6"),.character("4"),
             .character("4"),.character("2"),.character("6"),.space,.layout,.character("s"),
             .character("h"),.character("i"),.expand,.next,.previous,.choose(1)]
        var total=0,failures=0
        for h in [318,375]{
            for dark in [false,true]{
                let a=Pixels(height:h),b=Pixels(height:h)
                var state=PadComposition(lexicon:PadPinyin(url:url)!)
                let view=PadKeyboardView(model:state,height:CGFloat(h),frame:a.bounds,dark:dark)
                a.render(view,[a.bounds])
                for key in keys {
                    autoreleasepool{
                        let before=view.grid.faces.first{$0.key==key}?.rect
                        _=state.apply(key)
                        let rects=view.update(state,pressed:before)
                        a.render(view,rects);b.render(view,[b.bounds])
                        let delta=a.compare(b)
                        if delta>0 {
                            if failures<7 {print("mismatch",key,delta,h,dark)}
                            failures+=1;a.render(view,[a.bounds])
                        }
                        total+=1
                    }
                }
            }
        }
        var retained=0
        for _ in 0..<40 {
            weak var state:PadPinyin?
            weak var overlay:PadKeyboardView?
            autoreleasepool{
                let p=PadPinyin(url:url)!
                state=p
                let view=PadKeyboardView(model:PadComposition(lexicon:p),height:375,
                    frame:CGRect(x:0,y:0,width:1152,height:375))
                overlay=view
                var c=view.model
                _=c.apply(.character("n"))
                view.update(c,pressed:CGRect(x:40,y:40,width:72,height:62))
            }
            if state != nil || overlay != nil {retained+=1}
        }
        print("full/partial frames",total,"mismatches",failures,"retained after 40 releases",retained)
        if failures>0 || retained>0 {exit(1)}
    }
}
