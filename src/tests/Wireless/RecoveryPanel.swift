// Never activates an application or moves a user's window. The test panel and
// the virtual screen must stay at their original coordinates throughout.
import AppKit
import Darwin

private func report(_ message:String){print(message);fflush(stdout)}

// Only touched by the main run loop.
private final class SampleCount:@unchecked Sendable { var total=0 }
@main struct RecoveryPanel {
    @MainActor static func main(){
        alarm(105)
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        let candidates=NSScreen.screens.filter{ s in
            let id=s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0
            return id != 0 && id != CGMainDisplayID() && CGDisplayVendorNumber(id)==0x4D45 &&
                CGDisplayModelNumber(id)==0x0606 && CGDisplaySerialNumber(id)==0x06060307 &&
                CGDisplayIsInMirrorSet(id)==0 && CGDisplayIsAsleep(id)==0
        }
        guard candidates.count==1,let screen=candidates.first,
            let id=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else{exit(1)}
        let desktop=CGDisplayBounds(id),screenFrame=screen.frame
        let frame=CGRect(x:floor(screen.frame.midX-230),y:floor(screen.frame.midY-76),width:460,height:152)
        let panel=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.level = .floating
        panel.hidesOnDeactivate=false
        panel.isReleasedWhenClosed=false
        panel.ignoresMouseEvents=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.backgroundColor=NSColor(srgbRed:0.06,green:0.11,blue:0.19,alpha:1)
        let label=NSTextField(labelWithString:"padside     /     无线恢复测试")
        label.font = .systemFont(ofSize:21,weight:.medium)
        label.textColor = .white
        label.frame=NSRect(x:29,y:88,width:410,height:35)
        panel.contentView?.addSubview(label)
        let status=NSTextField(labelWithString:"")
        status.font = .monospacedDigitSystemFont(ofSize:16,weight:.regular)
        status.textColor = NSColor(srgbRed:0.69,green:0.84,blue:1,alpha:1)
        status.frame=NSRect(x:29,y:46,width:410,height:29)
        panel.contentView?.addSubview(status)
        panel.orderFrontRegardless()
        guard panel.screen==screen,panel.frame==frame else{exit(2)}
        let original=panel.windowNumber
        let start=ProcessInfo.processInfo.systemUptime
        let count=SampleCount()
        let timer=Timer(timeInterval:0.1,repeats:true){_ in
            guard CGDisplayIsActive(id) != 0,CGDisplayIsAsleep(id)==0,CGDisplayBounds(id)==desktop,
                panel.windowNumber==original,panel.frame==frame,panel.isVisible,
                panel.screen?.frame==screenFrame else{
                panel.orderOut(nil)
                report("MOVED")
                exit(3)
            }
            count.total+=1
            let elapsed=ProcessInfo.processInfo.systemUptime-start
            status.stringValue=String(format:"正在核对窗口位置   ·   %.1f 秒",elapsed)
            if count.total==3{report("READY \(id)")}
            if elapsed>90{report("TIMEOUT");exit(4)}
        }
        RunLoop.main.add(timer,forMode:.common)
        DispatchQueue.global().async{
            _=readLine()
            DispatchQueue.main.async{
                panel.orderOut(nil)
                report("PASS same display, same live window and position in \(count.total) samples")
                NSApp.terminate(nil)
            }
        }
        app.run()
    }
}
