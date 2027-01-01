import AppKit
import ApplicationServices

extension TouchTargets {
    static var unlocked:Bool {
        let session=CGSessionCopyCurrentDictionary() as? [String:Any]
        return session?[kCGSessionOnConsoleKey as String] as? Bool == true &&
            session?["CGSSessionScreenIsLocked"] as? Bool != true && CGDisplayIsAsleep(CGMainDisplayID())==0
    }
    // Result 1 means submitted, not that the system has another Space, that
    // animations completed, or that a particular app changed its document.
    static func tablet(_ action:TabletAction,at p:CGPoint,button:Bool,display:CGDirectDisplayID,area:CGRect)->UInt8 {
        guard unlocked,TouchOverlay.valid(display,area),area.contains(p) else{return 5}
        let held=CGEventSource.flagsState(.combinedSessionState)
        guard held.intersection([.maskShift,.maskCommand,.maskControl,.maskAlternate,.maskSecondaryFn]).isEmpty,
              !CGEventSource.buttonState(.combinedSessionState,button:.left),
              !CGEventSource.buttonState(.combinedSessionState,button:.right) else{return 6}
        endSwitcher()
        switch action {
        case .mission,.windows,.desktop:
            // Fixed system launcher. No inherited input, shell, or customizable
            // shortcut such as Command-D that could reach the front document.
            let child=Process()
            // macOS 27 needs Launch Services. Directly starting the internal
            // executable exits successfully without activating WindowManager.
            child.executableURL=URL(fileURLWithPath:"/usr/bin/open")
            child.arguments=["-n","/System/Applications/Mission Control.app","--args",
                             action == .mission ? "0":action == .desktop ? "1":"2"]
            child.standardInput=FileHandle.nullDevice
            child.standardOutput=FileHandle.nullDevice;child.standardError=FileHandle.nullDevice
            do {try child.run();return 1}catch{return 3}
        case .apps:
            for name in ["Apps","Launchpad"] {
                let url=URL(fileURLWithPath:"/System/Applications/"+name+".app")
                if FileManager.default.fileExists(atPath:url.path) {
                    let workspace=NSWorkspace.shared
                    return onTablet(area,delay:0.085) {workspace.open(url)}
                }
            }
            return 3
        case .spaceNext,.spacePrevious:
            return changeSpace(forward:action == .spaceNext,at:p,area:area)
        case .undo,.redo,.copy,.paste:
            return edit(action,at:p,button:button,area:area)
        case .appNext,.appPrevious:
            return TabletAppPicker.shared.cycle(forward:action == .appNext) ? 1:3
        case .switcher:
            return TabletAppPicker.shared.show(display,area) ? 1:3
        }
    }
    static func endSwitcher(){TabletAppPicker.shared.hide()}
    // Apps and Spaces select a display by the shared cursor even when the
    // keyboard event carries a location. WindowServer resolves this after
    // submission. Never block the main queue while it chooses the screen.
    private static func onTablet(_ area:CGRect,delay:TimeInterval,_ run:()->Bool)->UInt8 {
        guard let origin=CGEvent(source:nil)?.location else{return 3}
        if area.contains(origin) {return run() ? 1:3}
        guard NSEvent.pressedMouseButtons==0,
              CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:.mouseMoved)>0.075 else{return 6}
        var home:CGDirectDisplayID=0,count:UInt32=0
        let point=CGPoint(x:floor(area.midX),y:floor(area.midY))
        guard CGGetDisplaysWithPoint(origin,1,&home,&count) == .success,count==1,
              let back=CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:origin,mouseButton:.left)
        else{return 3}
        let bounds=CGDisplayBounds(home)
        back.setIntegerValueField(.eventSourceUserData,value:TouchOptions.tabletPointerMarker)
        guard CGEvent(source:nil)?.location==origin,CGWarpMouseCursorPosition(point) == .success else{return 6}
        let submitted=run()
        // Queue a tagged return after display selection. This preserves
        // fractional positions and never overrides another real mouse move.
        DispatchQueue.main.asyncAfter(deadline:.now()+(submitted ? delay:0)) {
            if CGDisplayIsActive(home) != 0,CGDisplayBounds(home)==bounds,bounds.contains(origin),
               NSEvent.pressedMouseButtons==0,let now=CGEvent(source:nil)?.location,
               abs(now.x-point.x)<1,abs(now.y-point.y)<1 {
                back.post(tap:.cghidEventTap)
            }
        }
        return submitted ? 1:3
    }
    private static func changeSpace(forward:Bool,at p:CGPoint,area:CGRect)->UInt8 {
        let key:CGKeyCode=forward ? 124:123
        let domain="com.apple.symbolichotkeys" as CFString
        if let hotkeys=CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString,domain) as? [String:Any],
           let item=hotkeys[forward ? "81":"79"] as? [String:Any] {
            if item["enabled"] as? Bool==false{return 3}
            if let config=item["value"] as? [String:Any] {
                guard let params=config["parameters"] as? [Int],params.count==3,params[1]==Int(key),
                      params[2]&0x1e0000==0x40000 else{return 3}
            }
        }
        return onTablet(area,delay:0.095) {
            // Allocate the events once the tablet is the current display.
            // Changing just their coordinates leaves the previous display
            // as the shortcut target on multi-monitor systems.
            guard let source=CGEventSource(stateID:.combinedSessionState),
                  let down=CGEvent(keyboardEventSource:source,virtualKey:key,keyDown:true),
                  let up=CGEvent(keyboardEventSource:source,virtualKey:key,keyDown:false) else{return false}
            let flags=CGEventSource.flagsState(.combinedSessionState)
            guard flags.intersection([.maskShift,.maskCommand,.maskControl,.maskAlternate,.maskSecondaryFn]).isEmpty else{return false}
            // Applying Control/Fn to keyUp too would latch the synthetic flags,
            // swallowing the following swipe and altering subsequent typing.
            down.flags=flags.union([.maskControl,.maskNumericPad,.maskSecondaryFn])
            up.flags=flags
            for ev in [down,up] {
                ev.location=p
                ev.setIntegerValueField(.eventSourceUserData,value:TouchOptions.tabletPointerMarker)
            }
            down.post(tap:.cghidEventTap)
            up.post(tap:.cghidEventTap)
            return true
        }
    }
}

// A nonactivating, local chooser instead of holding Command down while the
// tablet could disconnect. App icons are looked up only when requested.
private final class TabletAppPicker:NSObject {
    static let shared=TabletAppPicker()
    private var window:NSPanel?
    private var entries:[NSRunningApplication]=[]
    private var display:CGDirectDisplayID=0
    private var bounds=CGRect.zero
    private var order:[pid_t]=[],until=0.0
    private func candidates()->[NSRunningApplication]{
        let workspace=NSWorkspace.shared
        let foreground=workspace.frontmostApplication?.processIdentifier
        var apps=workspace.runningApplications.filter{$0.activationPolicy == .regular && !$0.isTerminated && $0.isFinishedLaunching}
        // Rank by window order. Only owner IDs are used. Don't read window
        // text, capture pixels, or build a history of activity.
        var rank=[pid_t:Int]()
        if let foreground {rank[foreground]=0}
        if let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],0) as? [[String:Any]] {
            for window in windows {
                guard window[kCGWindowLayer as String] as? Int==0,
                      let pid=window[kCGWindowOwnerPID as String] as? pid_t,rank[pid]==nil else{continue}
                rank[pid]=rank.count
            }
        }
        apps.sort{ (rank[$0.processIdentifier] ?? Int.max)<(rank[$1.processIdentifier] ?? Int.max) }
        return apps
    }
    func cycle(forward:Bool)->Bool{
        let apps=candidates(),now=ProcessInfo.processInfo.systemUptime
        guard apps.count>1,let current=NSWorkspace.shared.frontmostApplication?.processIdentifier else{return false}
        let identifiers=apps.map{$0.processIdentifier}
        if until<now || Set(order) != Set(identifiers){order=identifiers}
        guard let position=order.firstIndex(of:current) else{return false}
        let n=order.count,next=order[(position+(forward ? 1:n-1))%n]
        until=now+3.5
        return apps.first(where:{$0.processIdentifier==next})?.activate(options:[])==true
    }
    func show(_ id:CGDirectDisplayID,_ area:CGRect)->Bool{
        guard let screen=NSScreen.screens.first(where:{
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id
        }) else{return false}
        entries=candidates()
        guard !entries.isEmpty else{return false}
        let columns=min(entries.count,max(1,min(7,Int((screen.frame.width-54)/112))))
        let rows=(entries.count+columns-1)/columns
        let width=CGFloat(columns*112+36),height=min(CGFloat(rows*102+64),screen.visibleFrame.height-48)
        guard height>130 else{return false}
        let frame=CGRect(x:floor(screen.frame.midX-width/2),y:floor(screen.frame.midY-height/2),width:width,height:height)
        let panel=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.setFrame(frame,display:false)
        panel.level = .floating;panel.hidesOnDeactivate=false;panel.isFloatingPanel=true
        panel.becomesKeyOnlyIfNeeded=true;panel.isReleasedWhenClosed=false
        panel.backgroundColor = .clear;panel.isOpaque=false;panel.hasShadow=true
        let base=NSVisualEffectView(frame:CGRect(origin:.zero,size:frame.size))
        base.material = .popover;base.state = .active;base.wantsLayer=true
        base.layer?.cornerRadius=21;base.layer?.masksToBounds=true
        let label=NSTextField(labelWithString:"切换应用")
        label.font = .systemFont(ofSize:16,weight:.semibold)
        label.frame=CGRect(x:21,y:height-36,width:width-90,height:24);base.addSubview(label)
        let close=NSButton(image:NSImage(systemSymbolName:"xmark.circle.fill",accessibilityDescription:"关闭") ?? NSImage(),
                           target:self,action:#selector(hide))
        close.isBordered=false;close.frame=CGRect(x:width-48,y:height-44,width:36,height:36);base.addSubview(close)
        let scroll=NSScrollView(frame:CGRect(x:12,y:12,width:width-24,height:height-56))
        scroll.drawsBackground=false;scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        let grid=NSView(frame:CGRect(x:0,y:0,width:width-24,height:CGFloat(rows*102)))
        for (i,app) in entries.enumerated(){
            let btn=NSButton(title:app.localizedName ?? "App",image:app.icon ?? NSImage(),target:self,action:#selector(choose(_:)))
            btn.tag=i;btn.isBordered=false;btn.imagePosition = .imageAbove;btn.imageScaling = .scaleProportionallyUpOrDown
            btn.cell?.lineBreakMode = .byTruncatingTail;btn.font = .systemFont(ofSize:12)
            btn.frame=CGRect(x:CGFloat(i%columns*112+6),y:CGFloat((rows-1-i/columns)*102+8),width:104,height:84)
            grid.addSubview(btn)
        }
        scroll.documentView=grid;grid.scroll(NSPoint(x:0,y:max(0,grid.bounds.height-scroll.contentSize.height)))
        base.addSubview(scroll);panel.contentView=base
        display=id;bounds=area;window=panel;panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline:.now()+8){[weak panel] in
            if panel != nil,self.window===panel{self.hide()}
        }
        return true
    }
    @objc private func choose(_ button:NSButton){
        defer{hide()}
        guard button.window===window,entries.indices.contains(button.tag),TouchTargets.unlocked,
              TouchOverlay.valid(display,bounds),!entries[button.tag].isTerminated else{return}
        _=entries[button.tag].activate(options:[])
    }
    @objc func hide(){
        window?.orderOut(nil);window=nil;entries=[];display=0;bounds = .zero
    }
}
