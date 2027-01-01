import AppKit
import Darwin

struct PadKeyboardMetrics {
    static func mib()->Double{
        var info=task_vm_info_data_t()
        var count=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<integer_t>.size)
        let result=withUnsafeMutablePointer(to:&info){
            $0.withMemoryRebound(to:integer_t.self,capacity:Int(count)){
                task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
            }
        }
        precondition(result==KERN_SUCCESS)
        return Double(info.phys_footprint)/1048576
    }
    static func tick()->Double {Double(DispatchTime.now().uptimeNanoseconds)/1e6}
    static func percentile(_ x:[Double],_ q:Double)->Double{
        x.sorted()[max(0,Int(ceil(q*Double(x.count)))-1)]
    }
    static func log(_ data:[String:Any]){
        print(String(decoding:try! JSONSerialization.data(withJSONObject:data,options:[.sortedKeys]),as:UTF8.self))
        fflush(stdout)
    }
}

#if !LIVE_BOARD
@main struct Bench {
    static func run(_ url:URL,_ n:Int,compare:Bool)->[String:Any] {
        let initial=PadKeyboardMetrics.mib()
        var record:[String:Any]=["base":initial,"i":n]
        autoreleasepool{
            let t0=PadKeyboardMetrics.tick()
            let pinyin=PadPinyin(url:url)!
            let t1=PadKeyboardMetrics.tick()
            var model=PadComposition(lexicon:pinyin)
            let size=CGSize(width:1152,height:375)
            let view=PadKeyboardView(model:model,height:375,frame:CGRect(origin:.zero,size:size),dark:false)
            let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:2880,pixelsHigh:938,
                bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                bytesPerRow:0,bitsPerPixel:32)!
            let g=NSGraphicsContext(bitmapImageRep:bitmap)!.cgContext
            NSGraphicsContext.saveGraphicsState()
            g.translateBy(x:0,y:938)
            g.scaleBy(x:2.5,y:-2.5)
            NSGraphicsContext.current=NSGraphicsContext(cgContext:g,flipped:true)
            view.draw(view.bounds);g.flush()
            let t2=PadKeyboardMetrics.tick()
            record["lexicon_ms"]=t1-t0;record["first_frame_ms"]=t2-t0
            record["frame_mib"]=PadKeyboardMetrics.mib()-initial
            var times=[Double](),frames=[Double](),partial=[Double]()
            var committed=""
            for input in ["nihao","wuxianfuping","xiaomipingban","woaibeijingtiananmen"] {
                for c in input{
                    autoreleasepool{
                        let key=PadKey.character(String(c))
                        let hit=view.grid.faces.first{$0.key==key}!.rect
                        let t=PadKeyboardMetrics.tick()
                        _=model.apply(key)
                        times.append(PadKeyboardMetrics.tick()-t)
                        let changes=view.update(model,pressed:hit)
                        let prepared=PadKeyboardMetrics.tick()
                        g.saveGState()
                        g.clip(to:changes);g.clear(view.bounds)
                        view.draw(changes.reduce(.null){$0.union($1)})
                        g.restoreGState();g.flush()
                        partial.append(PadKeyboardMetrics.tick()-t)
                        if compare {
                            let reference=PadKeyboardMetrics.tick()
                            view.draw(view.bounds);g.flush()
                            frames.append(PadKeyboardMetrics.tick()-reference+prepared-t)
                        }
                    }
                }
                guard case .edit(.text(let output))=model.apply(.space) else{fatalError()}
                committed+=output
                let changes=view.update(model)
                g.saveGState();g.clip(to:changes);g.clear(view.bounds)
                view.draw(changes.reduce(.null){$0.union($1)})
                g.restoreGState();g.flush()
            }
            precondition(committed=="你好无线副屏小米平板我爱北京天安门")
            record["type_mib"]=PadKeyboardMetrics.mib()-initial
            record["key_ms"]=times;record["partial_draw_ms"]=partial
            if compare {record["full_draw_ms"]=frames}
            NSGraphicsContext.restoreGraphicsState()
        }
        // Allow the key-highlight timers to run between sessions.
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.12))
        record["closed_mib"]=PadKeyboardMetrics.mib()-initial
        return record
    }
    static func main(){
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let url=URL(fileURLWithPath:CommandLine.arguments[1])
        let compare=CommandLine.arguments.contains("--compare-full")
        for iteration in 0..<Int(CommandLine.arguments[2])!{
            PadKeyboardMetrics.log(run(url,iteration,compare:compare))
        }
    }
}
#endif
