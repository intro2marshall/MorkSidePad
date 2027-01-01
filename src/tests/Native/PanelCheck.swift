import AppKit

@main enum PanelCheck {
    static func main(){
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let display=NSScreen.screens.first(where:{scr in
            guard let id=(scr.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else{return false}
            return CGDisplayVendorNumber(id)==0x4d45 && CGDisplayModelNumber(id)==0x606 && CGDisplaySerialNumber(id)==0x6060307 &&
                CGMainDisplayID() != id && CGDisplayIsInMirrorSet(id)==0
        }) else{print("SKIP no independent Pad");exit(2)}
        let test=ProofPanel(screen:display,step:{_ in fatalError("unexpected direct input")})
        defer{test.close()}
        func settle(){
            let end=Date(timeIntervalSinceNow:0.25)
            while let event=app.nextEvent(matching:.any,until:end,inMode:.default,dequeue:true){
                app.sendEvent(event);app.updateWindows()
                if Date()>=end{break}
            }
        }
        settle()
        guard test.visible(on:display) else{print("FAIL cannot verify panel");exit(3)}
        test.confirm()
        settle()
        if CommandLine.arguments.count==2,let ownPanel=app.windows.first(where:{$0.title=="padside 系统触控测试" && $0.isVisible}){
            let t=Process()
            t.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            t.arguments=["-x","-o","-l",String(ownPanel.windowNumber),CommandLine.arguments[1]]
            try? t.run();t.waitUntilExit()
        }
        let rect=NSRect(x:display.frame.midX+73,y:display.frame.midY+50,width:39,height:40)
        let blocker=NSPanel(contentRect:rect,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        blocker.level=NSWindow.Level(rawValue:NSWindow.Level.popUpMenu.rawValue+1)
        blocker.orderFrontRegardless()
        settle()
        let rejects = !test.visible(on:display)
        blocker.orderOut(nil)
        settle()
        guard rejects && test.visible(on:display) else{print("FAIL overlay guard");exit(4)}
        print("PASS real tablet panel, frame, occlusion and dismissal; no input generated")
    }
}
