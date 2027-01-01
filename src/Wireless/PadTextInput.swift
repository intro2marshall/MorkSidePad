import AppKit
import Carbon.HIToolbox

/// Resolve only the field that actually received the tablet's tap. Never
/// read a field value, its selection, the clipboard, or an application title.
struct PadTextField {
    let pid:pid_t
    let display:CGDirectDisplayID
    let bounds:CGRect
    let window:AXUIElement
    let field:AXUIElement

    static let preference="padside.touchKeyboard"
    private static func element(_ owner:AXUIElement,_ attribute:String)->AXUIElement? {
        guard let value=WindowAX.value(owner,attribute),
              CFGetTypeID(value)==AXUIElementGetTypeID() else{return nil}
        let element=value as! AXUIElement
        AXUIElementSetMessagingTimeout(element,0.16)
        return element
    }
    private static func inside(_ field:AXUIElement,_ sought:String,limit:Int)->Bool {
        var node=field
        for _ in 0..<limit {
            guard let parent=element(node,kAXParentAttribute),!CFEqual(node,parent),
                  let role=WindowAX.value(parent,kAXRoleAttribute) as? String else{return false}
            if role==sought{return true}
            if role==kAXWindowRole || role==kAXApplicationRole{return false}
            node=parent
        }
        return false
    }
    private static func panel(_ id:CGDirectDisplayID)->Bool {
        id != 0 && id != CGMainDisplayID() && CGDisplayIsActive(id) != 0 &&
        CGDisplayIsAsleep(id)==0 && CGDisplayIsInMirrorSet(id)==0 &&
        CGDisplayVendorNumber(id)==0x4D45 && CGDisplayModelNumber(id)==0x0606 &&
        CGDisplaySerialNumber(id)==0x06060307
    }
    private static func ready()->Bool {
        let session=CGSessionCopyCurrentDictionary() as? [String:Any]
        return AXIsProcessTrusted() && !IsSecureEventInputEnabled() &&
            session?[kCGSessionOnConsoleKey as String] as? Bool == true &&
            session?["CGSSessionScreenIsLocked"] as? Bool != true &&
            (UserDefaults.standard.object(forKey:preference) as? Bool ?? true) &&
            TouchOptions.load().mode != .off
    }
    private static func writable(_ field:AXUIElement)->Bool {
        guard let role=WindowAX.value(field,kAXRoleAttribute) as? String,
              [kAXTextAreaRole,kAXTextFieldRole,kAXComboBoxRole].contains(role),
              WindowAX.value(field,kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              WindowAX.value(field,"AXProtectedContent") as? Bool != true,
              WindowAX.value(field,kAXEnabledAttribute) as? Bool != false,
              WindowAX.value(field,kAXFocusedAttribute) as? Bool != false,
              WindowAX.settable(field,kAXSelectedTextAttribute) else{return false}
        return true
    }
    private static func current(on id:CGDirectDisplayID,at point:CGPoint?)->Self? {
        guard ready(),panel(id) else{return nil}
        let bounds=CGDisplayBounds(id)
        let sys=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys,0.16)
        // A newly activated AppKit process can return AXCannotComplete to
        // the system-wide query until it has received a direct AX request.
        // Use the window server's foreground PID. Reject conflicting focus.
        guard let pid=NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid>1,pid != getpid() else{return nil}
        let app=WindowAX.app(pid)
        AXUIElementSetMessagingTimeout(app,0.16)
        // Chromium enables its web accessibility tree when a client requests
        // the application role. Without this first read, only browser chrome
        // may be present even though a web editor has focus. Do not modify
        // app flags, system permissions, or any user preference.
        _ = WindowAX.value(app,kAXRoleAttribute)
        guard let field=element(app,kAXFocusedUIElementAttribute),writable(field),
              let rect=WindowAX.rect(field),bounds.contains(CGPoint(x:rect.midX,y:rect.midY)),
              let window=element(field,kAXWindowAttribute),let front=element(app,kAXFocusedWindowAttribute),
              CFEqual(window,front),let windowBox=WindowAX.rect(window),windowBox.intersects(bounds)
            else{return nil}
        if let pt=point {
            // A toolbar may focus its narrow text field from the padding
            // directly above/below it. Never expand the horizontal hit area.
            let inField=rect.insetBy(dx:-2,dy:-2).contains(pt)
            guard windowBox.contains(pt),inField ||
                (rect.insetBy(dx:0,dy:-6).contains(pt) && inside(field,kAXToolbarRole,limit:6)) else{return nil}
            var hit:AXUIElement?
            guard AXUIElementCopyElementAtPosition(sys,Float(pt.x),Float(pt.y),&hit) == .success,
                  let hit else{return nil}
            var owner:pid_t=0
            guard AXUIElementGetPid(hit,&owner) == .success,owner==pid else{return nil}
            AXUIElementSetMessagingTimeout(hit,0.16)
            if !CFEqual(hit,field) {
                guard let top=element(hit,kAXWindowAttribute),CFEqual(top,window) else{return nil}
                // Chromium may return a layout group over a focused editor.
                // Reject controls sitting inside that editor (e.g. Send).
                let role=WindowAX.value(hit,kAXRoleAttribute) as? String ?? ""
                guard (inField || role==kAXGroupRole),
                      [kAXGroupRole,kAXStaticTextRole,"AXWebArea","AXLayoutArea"].contains(role) else{return nil}
            }
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier==pid else{return nil}
        if let focused=element(sys,kAXFocusedApplicationAttribute) {
            var owner:pid_t=0
            guard AXUIElementGetPid(focused,&owner) == .success,owner==pid else{return nil}
        }
        return Self(pid:pid,display:id,bounds:bounds,window:window,field:field)
    }
    static func resolve(x:UInt16,y:UInt16)->Self? {
        var ids=[CGDirectDisplayID](repeating:0,count:32)
        var count:UInt32=0
        guard CGGetActiveDisplayList(UInt32(ids.count),&ids,&count) == .success else{return nil}
        let pads=ids.prefix(Int(count)).filter(panel)
        guard pads.count==1,let id=pads.first else{return nil}
        let b=CGDisplayBounds(id)
        let point=CGPoint(x:min(b.maxX-1,b.minX+CGFloat(x)*b.width/65535),
                          y:min(b.maxY-1,b.minY+CGFloat(y)*b.height/65535))
        return current(on:id,at:point)
    }
    func stillFocused()->Bool {
        guard let now=Self.current(on:display,at:nil) else{return false}
        return pid==now.pid && bounds==now.bounds && CFEqual(window,now.window) && CFEqual(field,now.field)
    }
    func perform(_ edit:PadEdit,valid:()->Bool)->Bool {
        let code:CGKeyCode
        switch edit {
        case .text(let text):
            guard LANTextWire.validText(Data(text.utf8)) != nil,!text.contains("\n") else{return false}
            return insert(text,valid:valid)
        case .erase:code=CGKeyCode(kVK_Delete)
        case .left:code=CGKeyCode(kVK_LeftArrow)
        case .right:code=CGKeyCode(kVK_RightArrow)
        case .enter:code=CGKeyCode(kVK_Return)
        }
        let modifiers:CGEventFlags=[.maskCommand,.maskControl,.maskAlternate,.maskShift,.maskSecondaryFn]
        guard CGPreflightPostEventAccess(),let source=CGEventSource(stateID:.combinedSessionState),
              let down=CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:true),
              let up=CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:false),
              stillFocused(),valid(),CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty,
              NSWorkspace.shared.frontmostApplication?.processIdentifier==pid else{return false}
        down.flags=[];up.flags=[]
        down.postToPid(pid);up.postToPid(pid)
        return true
    }
    func insert(_ text:String,valid:()->Bool={true})->Bool {
        // Chromium acknowledges AXSelectedText for web editors without
        // changing the document. Choose one route before dispatch, never retry
        // an ambiguous write or read back a field value. Native text controls
        // and the browser address bar keep the field-specific AX operation.
        if Self.inside(field,"AXWebArea",limit:40) {
            guard CGPreflightPostEventAccess(),let source=CGEventSource(stateID:.combinedSessionState),
                  let down=CGEvent(keyboardEventSource:source,virtualKey:0xff,keyDown:true),
                  let up=CGEvent(keyboardEventSource:source,virtualKey:0xff,keyDown:false) else{return false}
            let units=Array(text.utf16)
            for event in [down,up] {
                event.flags=[]
                event.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
            }
            // A single Unicode payload addressed to the foreground process.
            // Never post globally, simulate Return or use the clipboard.
            let modifiers:CGEventFlags=[.maskCommand,.maskControl,.maskAlternate,.maskShift,.maskSecondaryFn]
            guard stillFocused(),valid(),
                  CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier==pid else{return false}
            down.postToPid(pid)
            up.postToPid(pid)
            return true
        }
        guard stillFocused(),valid() else{return false}
        return AXUIElementSetAttributeValue(field,kAXSelectedTextAttribute as CFString,text as CFString) == .success
    }
}

/// Watch only pointer events while editing. Test positions against the overlay
/// without storing coordinates, keyboard events or input history.
private final class PadPointerWatcher {
    private var global:Any?
    private var local:Any?
    private static let events:NSEvent.EventTypeMask = [.mouseMoved,.leftMouseDown,.rightMouseDown,
        .otherMouseDown,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged,.scrollWheel]
    func start(_ mouse:@escaping (CGPoint?)->Void){
        precondition(Thread.isMainThread)
        stop()
        func handle(_ event:NSEvent){
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != TouchOptions.tabletPointerMarker
                else{return}
            mouse(event.cgEvent?.location)
        }
        global=NSEvent.addGlobalMonitorForEvents(matching:Self.events,handler:handle)
        local=NSEvent.addLocalMonitorForEvents(matching:Self.events){ event in handle(event);return event }
    }
    func stop(){
        precondition(Thread.isMainThread)
        if let global {NSEvent.removeMonitor(global)}
        if let local {NSEvent.removeMonitor(local)}
        global=nil;local=nil
    }
}

final class PadTextInput:MacKeyboardTarget,PadDirectTarget {
    private let surface=PadKeyboardSurface()
    var usesMacKeyboard:Bool {PadKeyboardLayout.onMac}
    var usbRows:ClosedRange<UInt16>? {surface.coverage?.dock.usbRows}
    func monitorUSBRegion(_ observer:(()->Void)?){surface.monitorRegion(observer)}
    func coversKey(x:UInt16,y:UInt16)->Bool {surface.covers(x:x,y:y)}
    func pressKey(x:UInt16,y:UInt16){surface.tap(x:x,y:y)}
    func beginKeyboard(x:UInt16,y:UInt16,finished:@escaping ()->Void) {
        start(x:x,y:y){[weak self] id,found in
            guard let self else{return}
            guard found,active(id),usesMacKeyboard,let target=field,
                  let dict=PadPinyin(url:PadPinyin.bundled) else{finished();return}
            let state=PadComposition(lexicon:dict,layout:PadKeyboardLayout.preferred)
            let dock=PadKeyboardDock(tapY:y)
            DispatchQueue.main.async{[weak self] in
                guard let self,active(id),usesMacKeyboard,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier==target.pid else {finished();return}
                let visible=surface.present(id:id,display:target.display,bounds:target.bounds,
                                            dock:dock,model:state){[weak self] effect in
                    guard let self,active(id),usesMacKeyboard else{return}
                    switch effect {
                    case .paint: break
                    case .cancel: finished()
                    case .edit(let edit):
                        enqueue(edit,id:id,mac:true){[weak self] accepted in
                            guard !accepted,let self,active(id) else{return}
                            surface.failed(id:id,finished:finished)
                        }
                    }
                }
                if !visible {finished()}
            }
        }
    }
    private let pointer=PadPointerWatcher()
    private let systemRelease:Bool
    init(systemRelease:Bool=false) { self.systemRelease=systemRelease }
    private let queue=DispatchQueue(label:"local.padside.ime.ax",qos:.userInitiated)
    private let lock=NSLock()
    private var generation:UInt64=0
    private var field:PadTextField?
    private func active(_ id:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        return generation==id
    }
    func dismiss(){
        lock.lock();generation &+= 1;lock.unlock()
        surface.hide()
        DispatchQueue.main.async{[pointer] in pointer.stop()}
        queue.async{[weak self] in self?.field=nil}
    }
    func begin(x:UInt16,y:UInt16,reply:@escaping (Bool)->Void) {
        start(x:x,y:y){_,ok in reply(ok)}
    }
    private func start(x:UInt16,y:UInt16,callback:@escaping (UInt64,Bool)->Void) {
        lock.lock();generation &+= 1;let id=generation;lock.unlock()
        let reply:(Bool)->Void={ok in callback(id,ok)}
        // Watch during the focus probe too. Compatibility events carry the
        // tablet marker. Give the separate native HID release time to arrive.
        DispatchQueue.main.asyncAfter(deadline:.now()+(systemRelease ? 0.060:0)){[weak self] in
            guard let self,active(id) else{return}
            pointer.start{[weak self] point in
                guard let self,active(id) else{return}
                surface.pointer(point,native:systemRelease){[weak self] in
                    guard let self,active(id) else{return}
                    dismiss()
                    reply(false)
                }
            }
        }
        queue.asyncAfter(deadline:.now()+0.085){[weak self] in
            self?.probe(id,x,y,tries:5,reply:reply)
        }
    }
    private func probe(_ id:UInt64,_ x:UInt16,_ y:UInt16,tries:Int,reply:@escaping (Bool)->Void) {
        guard active(id) else{return}
        if let target=PadTextField.resolve(x:x,y:y) {
            guard active(id) else{return}
            field=target
            reply(true)
            watch(id,reply:reply)
        }else if tries>1 {
            // Newly activated web views can populate their focus tree late.
            let delay:TimeInterval=tries>3 ? 0.095 : 0.17
            queue.asyncAfter(deadline:.now()+delay){[weak self] in
                self?.probe(id,x,y,tries:tries-1,reply:reply)
            }
        }else{reply(false)}
    }
    private func watch(_ id:UInt64,reply:@escaping (Bool)->Void){
        queue.asyncAfter(deadline:.now()+0.45){[weak self] in
            guard let self,active(id),let field else{return}
            if field.stillFocused() && (surface.coverage==nil || usesMacKeyboard) {
                watch(id,reply:reply)
            }else{self.field=nil;reply(false)}
        }
    }
    // Revalidate the same field on the serial AX queue for every operation.
    // A new tap, lost focus or an uncertain write invalidates subsequent work.
    private var pendingEdits=0
    private func enqueue(_ edit:PadEdit,id:UInt64,mac:Bool,reply:@escaping(Bool)->Void){
        lock.lock()
        guard generation==id,pendingEdits<32 else{lock.unlock();reply(false);return}
        pendingEdits+=1;lock.unlock()
        queue.async{[weak self] in
            guard let self else{return}
            defer{lock.lock();pendingEdits-=1;lock.unlock()}
            guard active(id),let pinned=field,usesMacKeyboard==mac else{reply(false);return}
            let ok=pinned.perform(edit){self.active(id) && self.usesMacKeyboard==mac}
            if !ok {field=nil}
            reply(ok)
        }
    }
    func directEdit(_ edit:PadEdit,reply:@escaping(Bool)->Void) {
        lock.lock();let id=generation;lock.unlock()
        enqueue(edit,id:id,mac:false,reply:reply)
    }
    func insert(_ text:String,reply:@escaping (Bool)->Void){
        lock.lock();let id=generation;lock.unlock()
        queue.async{[weak self] in
            guard let self,active(id),let target=field else{reply(false);return}
            field=nil
            reply(target.insert(text){self.active(id)})
        }
    }
}
