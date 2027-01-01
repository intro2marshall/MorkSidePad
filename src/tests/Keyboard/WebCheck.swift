import AppKit

// Read-only point and field verification. Only return a test point for the
// private local page with the exact controls in fields.html on the Pad.
@main struct WebCheck {
    private static let names=["find","note","chat","reader","protected"]
    private static let roles=[kAXTextFieldRole,kAXTextAreaRole,kAXTextAreaRole,kAXTextFieldRole,kAXTextFieldRole]
    static func main() {
        let appkit=NSApplication.shared
        appkit.setActivationPolicy(.prohibited)
        guard AXIsProcessTrusted(),let layout=PadScreens.current(),
              let browser=NSRunningApplication.runningApplications(withBundleIdentifier:"com.citrolabs.ego.lite").first,
              !browser.isHidden,let cmd=CommandLine.arguments.last,(names.contains(cmd) || cmd=="toolbar") else{exit(1)}
        let app=WindowAX.app(browser.processIdentifier)
        _ = WindowAX.value(app,kAXRoleAttribute)
        let visible=VisibleWindow.list(restrictTo:browser.processIdentifier)
        let windows=(WindowAX.value(app,kAXWindowsAttribute) as? [AXUIElement] ?? []).filter{
            guard let id=WindowAX.number($0),let rect=WindowAX.rect($0),layout.owner(of:rect)==layout.pad.id else{return false}
            return visible.contains{$0.key.number==id}
        }
        guard windows.count==1,let win=windows.first,let number=WindowAX.number(win) else{print("NO_PAD_WINDOW");exit(2)}
        var count=0
        var fields=[AXUIElement](),address=[AXUIElement]()
        func visit(_ element:AXUIElement,_ web:Bool,_ level:Int){
            guard count<380,level<28 else{return}
            count+=1
            let role=WindowAX.value(element,kAXRoleAttribute) as? String ?? ""
            if !web,role==kAXTextFieldRole,let r=WindowAX.rect(element),let frame=WindowAX.rect(win),
               r.minY>=frame.minY,r.maxY<=frame.minY+56,r.width>100{address.append(element)}
            if web,roles.contains(role){
                fields.append(element)
                return
            }
            for child in (WindowAX.value(element,kAXChildrenAttribute) as? [AXUIElement] ?? []){
                visit(child,web || role=="AXWebArea",level+1)
            }
        }
        visit(win,false,0)
        guard fields.count==5 else{print("NO_MATCH",fields.count);exit(3)}
        let ids=fields.enumerated().map{i,v in WindowAX.value(v,"AXDOMIdentifier") as? String==names[i]}
        let geometry=fields.compactMap{WindowAX.rect($0)}
        let shape=fields.enumerated().allSatisfy{i,v in WindowAX.value(v,kAXRoleAttribute) as? String==roles[i]}
        let editable=fields.map{WindowAX.settable($0,kAXSelectedTextAttribute)}
        let secure=WindowAX.value(fields[4],kAXSubroleAttribute) as? String==kAXSecureTextFieldSubrole
        guard shape,geometry.count==5,editable.prefix(4).elementsEqual([true,true,true,false]),
              secure,ids.allSatisfy({$0}) else{
            print("CONTROL_CHECK",ids,"shape",shape,"editable",editable,"secure",secure)
            exit(4)
        }
        let rect:CGRect
        if cmd=="toolbar" {
            guard address.count==1,let b=WindowAX.rect(address[0]) else{print("NO_ADDRESS");exit(7)}
            rect=b
        }else{rect=geometry[names.firstIndex(of:cmd)!]}
        let b=layout.pad.bounds
        guard b.contains(rect),rect.width>70,rect.height>12 else{exit(5)}
        let p=CGPoint(x:rect.midX,y:rect.midY)
        let local=CGPoint(x:p.x,y:CGDisplayBounds(CGMainDisplayID()).height-p.y)
        let candidate=NSWindow.windowNumber(at:local,belowWindowWithWindowNumber:0)
        var hit:AXUIElement?
        var pid:pid_t=0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.x),Float(p.y),&hit) == .success,
              let hit,AXUIElementGetPid(hit,&pid) == .success,pid==browser.processIdentifier,
              candidate==Int(number),let hitWindow=WindowAX.value(hit,kAXWindowAttribute),CFEqual(win,hitWindow) else{
            print("OBSTRUCTED",candidate==Int(number),"hit owner",pid==browser.processIdentifier,"test front",browser.isActive)
            exit(6)
        }
        if cmd=="toolbar", !CFEqual(hit,address[0]){
            guard WindowAX.value(hit,kAXRoleAttribute) as? String == kAXGroupRole,
                  WindowAX.rect(hit)?.contains(p)==true else{print("NON_EDITABLE_HIT");exit(7)}
        }
        let x=(p.x-b.minX)/b.width,y=(p.y-b.minY)/b.height
        let target=PadTextField.resolve(x:UInt16(x*65535),y:UInt16(y*65535))
        print("SAFE \(Int((x*2880).rounded())) \(Int((y*1800).rounded())) active=\(browser.isActive) eligible=\(target?.pid==pid && target?.stillFocused()==true)")
    }
}
