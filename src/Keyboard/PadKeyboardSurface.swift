import AppKit

final class PadKeyboardPanel:NSPanel {
    override var canBecomeMain:Bool {false}
    override var canBecomeKey:Bool {false}
    init(rect:CGRect) {
        super.init(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isFloatingPanel=true;becomesKeyOnlyIfNeeded=true
        isOpaque=false;backgroundColor = .clear;hasShadow=false
        hidesOnDeactivate=false;isReleasedWhenClosed=false;isMovable=false
        level = .popUpMenu
        isExcludedFromWindowsMenu=true;acceptsMouseMovedEvents=true
        collectionBehavior=[.canJoinAllSpaces,.stationary,.fullScreenAuxiliary,.ignoresCycle]
        animationBehavior = .none
        setFrame(rect,display:false)
    }
}

/// A non-activating panel on the existing virtual display. Its pixels ride
/// padside's ordinary video stream. All AppKit state is main-thread only.
/// The network/USB queue can read only an immutable contact region.
final class PadKeyboardSurface {
    struct Coverage {
        let id:UInt64
        let dock:PadKeyboardDock
        let displayBounds:CGRect
        func covers(position:CGPoint)->Bool {
            guard displayBounds.contains(position) else{return false}
            let y=(position.y-displayBounds.minY)*720/displayBounds.height
            return y>=dock.top && y<dock.top+dock.height
        }
    }
    private let lock=NSLock()
    private var area:Coverage?
    private var panel:PadKeyboardPanel?
    private var view:PadKeyboardView?
    private var onAction:((PadComposition.Effect)->Void)?
    private var showing:UInt64?
    private var lastPress:TimeInterval = -.infinity
    private var mouseStamp=0
    private var submitting=false
    private var screenObserver:NSObjectProtocol?
    private var sleepObserver:NSObjectProtocol?
    private var focusObserver:NSObjectProtocol?
    private var deferredPointer:DispatchWorkItem?
    var coverage:Coverage? {
        lock.lock();defer{lock.unlock()}
        return area
    }
    private var regionChanged:(()->Void)?
    func monitorRegion(_ observer:(()->Void)?){
        lock.lock();regionChanged=observer;lock.unlock()
    }
    private func publish(_ next:Coverage?){
        lock.lock()
        let notify=area?.id != next?.id ? regionChanged:nil
        area=next
        lock.unlock()
        notify?()
    }
    func covers(x:UInt16,y:UInt16)->Bool {coverage?.dock.covers(x,y) ?? false}
    @discardableResult
    func present(id:UInt64,display:CGDirectDisplayID,bounds:CGRect,dock:PadKeyboardDock,
                 model:PadComposition,action:@escaping(PadComposition.Effect)->Void)->Bool{
        precondition(Thread.isMainThread)
        guard display != CGMainDisplayID(),CGDisplayIsActive(display) != 0,
              CGDisplayIsInMirrorSet(display)==0, CGDisplayIsAsleep(display)==0,
              CGDisplayBounds(display)==bounds,
              let screen=NSScreen.screens.first(where:{
                  ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==display
              }),screen.frame.width>0,screen.frame.height>0 else{return false}
        let next=mount(id:id,screen:screen.frame,bounds:bounds,dock:dock,model:model,action:action)
        next.orderFrontRegardless()
        next.displayIfNeeded()
        let assigned=next.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        guard next.isVisible,assigned?.uint32Value==display,!next.isKeyWindow else{remove();return false}
        let workspace=NSWorkspace.shared
        let original=workspace.frontmostApplication?.processIdentifier
        let stop={ [weak self] in
            guard let self,showing==id else{return}
            let end=onAction
            remove()
            end?(.cancel)
        }
        screenObserver=NotificationCenter.default.addObserver(
            forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){ _ in stop() }
        sleepObserver=workspace.notificationCenter.addObserver(
            forName:NSWorkspace.screensDidSleepNotification,object:nil,queue:.main){ _ in stop() }
        focusObserver=workspace.notificationCenter.addObserver(
            forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main){ _ in
                if NSWorkspace.shared.frontmostApplication?.processIdentifier != original {stop()}
            }
        return true
    }
    /// Construct the view and publish its touch geometry before ordering a
    /// window. The display guard and visibility check belong to present().
    private func mount(id:UInt64,screen:CGRect,bounds:CGRect,dock:PadKeyboardDock,model:PadComposition,
                       action:@escaping(PadComposition.Effect)->Void)->PadKeyboardPanel {
        precondition(Thread.isMainThread)
        remove()
        let rect=dock.panelFrame(screen:screen)
        let next=PadKeyboardPanel(rect:rect)
        let content=PadKeyboardView(model:model,height:dock.height,frame:CGRect(origin:.zero,size:rect.size))
        next.contentView=content
        next.setFrame(rect,display:false)
        panel=next;view=content;showing=id
        lastPress = -.infinity;submitting=false
        onAction=action
        publish(Coverage(id:id,dock:dock,displayBounds:bounds))
        return next
    }
    /// A matching finger ticket, never a mouse-down, advances composition.
    func tap(x:UInt16,y:UInt16) {
        guard let snapshot=coverage, snapshot.dock.covers(x,y) else{return}
        DispatchQueue.main.async{[weak self] in
            guard let self,showing==snapshot.id,coverage?.id==snapshot.id,let view,!submitting else{return}
            deferredPointer?.cancel();deferredPointer=nil
            mouseStamp &+= 1
            lastPress=ProcessInfo.processInfo.systemUptime
            guard let face=view.grid.hit(snapshot.dock.position(x,y)) else{return}
            var state=view.model
            let result=state.apply(face.key)
            submitting = result == .cancel
            view.update(state,pressed:face.rect)
            if result != .paint {onAction?(result)}
        }
    }
    /// USB native HID may post its pointer before the independently authenticated
    /// finger ticket. Wait at most one tap interval inside this panel. A real
    /// mouse is never permitted to send a key and dismisses the keyboard.
    func pointer(_ point:CGPoint?,native:Bool,dismiss:@escaping ()->Void) {
        precondition(Thread.isMainThread)
        guard let current=coverage,native,let point,current.covers(position:point) else{
            dismiss();return
        }
        if ProcessInfo.processInfo.systemUptime-lastPress<0.075{return}
        // Do not debounce continuous mouse movement indefinitely. A finger
        // ticket cancels this one pending operation, regardless of drag events.
        guard deferredPointer==nil else{return}
        mouseStamp &+= 1
        let stamp=mouseStamp
        let task=DispatchWorkItem{[weak self] in
            guard let self,showing==current.id,mouseStamp==stamp else{return}
            deferredPointer=nil
            dismiss()
        }
        deferredPointer=task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.395,execute:task)
    }
    func failed(id:UInt64,finished:@escaping ()->Void){
        DispatchQueue.main.async{[weak self] in
            guard let self,showing==id,let view else{finished();return}
            submitting=true
            var model=view.model
            model.discardWithMessage("输入焦点已变化，请重新轻点输入框")
            view.update(model)
            DispatchQueue.main.asyncAfter(deadline:.now()+1.0,execute:finished)
        }
    }
    private func unregister(){
        if let screenObserver {NotificationCenter.default.removeObserver(screenObserver)}
        if let sleepObserver {NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)}
        if let focusObserver {NSWorkspace.shared.notificationCenter.removeObserver(focusObserver)}
        screenObserver=nil;sleepObserver=nil;focusObserver=nil
        deferredPointer?.cancel();deferredPointer=nil
    }
    func hide() {
        // Invalidate hit testing immediately on the transport queue. An old
        // dismissal must not remove a new panel presented before the next turn.
        if Thread.isMainThread {remove();return}
        publish(nil)
        DispatchQueue.main.async{[weak self] in
            guard let self,coverage == nil else{return}
            remove()
        }
    }
    private func remove() {
        precondition(Thread.isMainThread)
        publish(nil)
        unregister()
        mouseStamp &+= 1;showing=nil;submitting=false;onAction=nil
        panel?.orderOut(nil)
        panel?.contentView=nil
        view=nil;panel=nil
    }
    deinit {
        let last=panel,screen=screenObserver,sleep=sleepObserver,focus=focusObserver
        deferredPointer?.cancel()
        DispatchQueue.main.async{
            if let screen {NotificationCenter.default.removeObserver(screen)}
            if let sleep {NSWorkspace.shared.notificationCenter.removeObserver(sleep)}
            if let focus {NSWorkspace.shared.notificationCenter.removeObserver(focus)}
            last?.orderOut(nil);last?.contentView=nil
        }
    }
}
