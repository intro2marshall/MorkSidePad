import AppKit
import Darwin

// Temporary, unsaved test fields on the verified tablet. No app installation,
// clipboard, key events, or access to the contents of other windows.
private final class TestWindow:NSPanel {
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {true}
}
private func report(_ s:String){print(s);fflush(stdout)}

@main final class Fixture:NSObject,NSApplicationDelegate {
    private var window:TestWindow!
    private var screen:NSScreen!
    private var display:CGDirectDisplayID=0
    private var previous:NSRunningApplication?
    private let field=NSTextView(), second=NSTextView()
    private let secret=NSSecureTextField()
    private let neutral=NSButton()
    private var cursorBefore:CGPoint?
    private var cursorSet:CGPoint?

    static func main(){
        let app=NSApplication.shared
        let fixture=Fixture()
        fixture.previous=NSWorkspace.shared.frontmostApplication
        app.setActivationPolicy(.accessory)
        app.delegate=fixture
        withExtendedLifetime(fixture){app.run()}
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard let pad=NSScreen.screens.first(where:{s in
            let id=s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0
            guard id != 0,id != CGMainDisplayID(),CGDisplayVendorNumber(id)==0x4d45,
                CGDisplayModelNumber(id)==0x0606,CGDisplaySerialNumber(id)==0x06060307,
                CGDisplayIsInMirrorSet(id)==0,CGDisplayIsAsleep(id)==0 else{return false}
            display=id
            return true
        }) else{report("NO_SCREEN");exit(1)}
        screen=pad
        let frame=screen.frame
        window=TestWindow(contentRect:CGRect(origin:.zero,size:frame.size),styleMask:[.borderless],backing:.buffered,defer:false,screen:pad)
        window.isReleasedWhenClosed=false
        window.hidesOnDeactivate=false
        window.isFloatingPanel=true
        window.level = .floating
        window.setFrame(frame,display:true)
        window.backgroundColor=NSColor(srgbRed:0.065,green:0.11,blue:0.20,alpha:1)
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        window.hasShadow=false
        let content=window.contentView!
        let w=min(720,frame.width*0.72), h=min(80,frame.height*0.105), x=(frame.width-w)/2
        func box(_ y:CGFloat,_ height:CGFloat)->CGRect{
            CGRect(x:x,y:frame.height*(1-y)-height/2,width:w,height:height)
        }
        func title(_ text:String,_ y:CGFloat,_ size:CGFloat){
            let view=NSTextField(labelWithString:text)
            view.frame=box(y,size*1.6)
            view.textColor = .white
            view.font = .systemFont(ofSize:size,weight:.medium)
            content.addSubview(view)
        }
        title("MorkSidePad     /     平板输入测试",0.085,23)
        title("仅测试窗口接收文字，关闭后清空",0.14,15)
        for (i,text) in [field,second].enumerated(){
            let y:CGFloat=i==0 ? 0.265:0.46
            title(i==0 ? "输入框 A":"输入框 B",y-0.09,15)
            text.frame=box(y,h)
            text.isRichText=false
            text.isEditable=true
            text.isSelectable=true
            text.isAutomaticSpellingCorrectionEnabled=false
            text.isAutomaticTextCompletionEnabled=false
            text.isVerticallyResizable=false
            text.isHorizontallyResizable=false
            text.textContainerInset=NSSize(width:14,height:10)
            text.backgroundColor = .white
            text.textColor = .black
            text.font = .systemFont(ofSize:22)
            content.addSubview(text)
        }
        title("安全输入框",0.58,15)
        secret.frame=box(0.65,42)
        secret.font = .systemFont(ofSize:21)
        content.addSubview(secret)
        neutral.frame=box(0.8,52)
        neutral.title="普通按钮"
        neutral.bezelStyle = .regularSquare
        neutral.target=self
        neutral.action=#selector(clearFocus)
        content.addSubview(neutral)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.17){[self] in
            window.setFrame(frame,display:true)
            window.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35){[self] in
            clearFocus()
            report("READY \(display)")
        }
        DispatchQueue.global(qos:.userInitiated).async{[self] in
            while let command=readLine(){
                DispatchQueue.main.async{[self] in run(command)}
            }
            DispatchQueue.main.async{[self] in finish()}
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+120){[self] in finish()}
    }
    @objc private func clearFocus(){window.makeFirstResponder(nil)}
    private func safe(_ view:NSView)->CGPoint? {
        guard window.isKeyWindow,NSApp.isActive,window.isVisible,
              window.frame==screen.frame,CGDisplayIsActive(display) != 0,
              window.screen?.frame==screen.frame else{return nil}
        let p=window.convertPoint(toScreen:view.convert(CGPoint(x:view.bounds.midX,y:view.bounds.midY),to:nil))
        let here=CGPoint(x:p.x,y:CGDisplayBounds(CGMainDisplayID()).height-p.y)
        guard window.isOnActiveSpace,window.occlusionState.contains(.visible),
              NSWindow.windowNumber(at:p,belowWindowWithWindowNumber:0)==window.windowNumber else{return nil}
        var hit:AXUIElement?
        var pid:pid_t=0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(here.x),Float(here.y),&hit) == .success,
              let hit,AXUIElementGetPid(hit,&pid) == .success,pid==getpid() else{return nil}
        let b=screen.frame
        return CGPoint(x:(p.x-b.minX)/b.width,y:(b.maxY-p.y)/b.height)
    }
    private func run(_ cmd:String){
        if cmd=="quit"{finish();return}
        guard safe(field) != nil else{
            let front=NSWorkspace.shared.frontmostApplication
            let owner=front?.bundleIdentifier=="local.padside.xiaomi6pro" ? "controller" :
                front?.processIdentifier==previous?.processIdentifier ? "previous" :
                front?.processIdentifier==getpid() ? "fixture":"other"
            fputs("Active target: \(owner)\n",stderr)
            let fields=[window.isKeyWindow,NSApp.isActive,window.isVisible,window.frame==screen.frame,
                        CGDisplayIsActive(display) != 0,window.screen?.frame==screen.frame,
                        window.isOnActiveSpace,window.occlusionState.contains(.visible)]
            fputs("Test window state (key, front, visible, frame, active, screen, space, occlusion): \(fields)\n",stderr)
            report("INACTIVE");return
        }
        #if MOBILE_KEYBOARD_TRIAL
        if cmd=="board" || cmd.hasPrefix("at ") {checkBoard(cmd);return}
        if cmd=="selectFirst" {
            guard window.firstResponder === field,field.string=="你好",second.string.isEmpty else{report("UNSAFE");return}
            field.setSelectedRange(NSRange(location:0,length:1))
            report("OK")
            return
        }
        if cmd.hasPrefix("expect ") {
            report(field.string==String(cmd.dropFirst(7)) && second.string.isEmpty ? "MATCH":"MISMATCH")
            return
        }
        #endif
        switch cmd {
        case "status":
            let focus=window.firstResponder === field ? "A" : window.firstResponder === second ? "B" :
                secret.currentEditor() != nil ? "secure":"none"
            report("STATUS focus=\(focus) empty=\(field.string.isEmpty) chinese=\(field.string=="你好") secondEmpty=\(second.string.isEmpty)")
        case "clear":
            field.string="";second.string="";clearFocus();report("OK")
        case "selectB":
            window.makeFirstResponder(second);report("OK")
        case "selectA":
            window.makeFirstResponder(field);report("OK")
        case "mouse","macClick":
            // Offer clicks only at the safe, disposable field on the test panel.
            guard let center=safe(field) else{report("UNSAFE");return}
            let bounds=CGDisplayBounds(display)
            if cursorBefore==nil {cursorBefore=CGEvent(source:nil)?.location}
            let point=cmd=="macClick" ? center:CGPoint(x:0.22,y:0.39)
            let p=CGPoint(x:bounds.minX+bounds.width*point.x,y:bounds.minY+bounds.height*point.y)
            cursorSet=p
            let events:[CGEventType]=cmd=="macClick" ? [.mouseMoved,.leftMouseDown,.leftMouseUp]:[.mouseMoved]
            for kind in events{
                guard let e=CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:p,mouseButton:.left)
                    else{report("NO_MOUSE");return}
                e.post(tap:.cghidEventTap)
            }
            report("OK")
        default:
            let views:[String:NSView]=["field":field,"second":second,"secure":secret,"neutral":neutral]
            guard let view=views[cmd],let p=safe(view) else{report("UNSAFE");return}
            report("SAFE \(Int((p.x*2880).rounded())) \(Int((p.y*1800).rounded()))")
        }
    }
    private func finish(){
        if let start=cursorBefore,let end=cursorSet,let current=CGEvent(source:nil)?.location,
           abs(current.x-end.x)<2,abs(current.y-end.y)<2{CGWarpMouseCursorPosition(start)}
        let restore=window.isKeyWindow && NSApp.isActive
        window.orderOut(nil)
        if restore{previous?.activate(options:[])}
        NSApp.terminate(nil)
    }
}
