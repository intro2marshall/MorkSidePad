import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Public pointer and pixel-wheel events on the independent Xiaomi display only.
/// Gesture recognition lives in FingerMotion and never posts system gesture events.
final class InputInjector {
    private let queue=DispatchQueue(label:"padside.input",qos:.userInteractive)
    private let targetQueue=DispatchQueue(label:"padside.controls",qos:.userInitiated)
    private var options=TouchOptions.load()
    private var observer:NSObjectProtocol?
    private var motion=FingerMotion()
    private var activeID:CGDirectDisplayID=0
    private var area=CGRect.zero
    private var permitted=false
    private var sequence=0
    private var lastTap=0.0, lastTapPoint=CGPoint.zero, clicks=0
    private var anchor=CGPoint.zero, remainder=CGPoint.zero
    private var scrolling=false, panOnly=false
    private var panClock:DispatchSourceTimer?
    private var pending=CGPoint.zero
    private var lastDelta=0.0
    private var coastClock:DispatchSourceTimer?
    private var speed=CGPoint.zero, coastAt=0.0, tickAt=0.0
    private var homePoint:CGPoint?, lastPointer:CGPoint?
    private var homeDisplay:CGDirectDisplayID=0
    private var homeArea=CGRect.zero
    private var wheelTarget:WheelTarget?
    private var tookOver=false
    private var returning:(from:CGPoint,to:CGPoint,until:Double)?
    private var zoomDelta=0.0, commandAt=0.0
    private var actionBusy=false,actionUnsupported=false
    private var tabletFeedback=false
    // An untagged mouse movement supersedes a saved position. Never pull a
    // hardware pointer back after someone has resumed using their Mac.
    func mouseResumed() {
        queue.async { [self] in
            returning=nil
            guard !motion.idle || speed != .zero || homePoint != nil else{return}
            homePoint=nil
            // Window-directed scrolling is independent of the shared mouse.
            // Keep it alive while the user moves the pointer on the Mac.
            if lastPointer == nil && (wheelTarget != nil || motion.keepPendingPan()) {return}
            tookOver=true
            reset()
        }
    }
    func setTabletFeedback(_ active:Bool){queue.async{ [self] in tabletFeedback=active }}
    private var taps=0,drags=0,holds=0,pans=0,coasts=0,pinches=0,turns=0
    private var lastPrint=0.0
    private var now:Double {ProcessInfo.processInfo.systemUptime}

    init(){
        permitted=CGPreflightPostEventAccess() || AXIsProcessTrusted()
        Log.info(permitted ? "touch input ready (direct + mouse)" : "waiting for user to allow touch input in Accessibility")
        observer=DistributedNotificationCenter.default().addObserver(forName:TouchOptions.changed,object:nil,queue:nil){[weak self] _ in
            self?.queue.async{ [weak self] in
                guard let self else{return}
                let settings=TouchOptions.load()
                if settings.mode != self.options.mode {self.reset()}
                if !settings.momentum && self.speed != .zero {
                    self.endWheel(cancelled:true)
                    self.speed = .zero
                    self.restorePointer()
                }
                self.options=settings
            }
        }
    }
    deinit {if let observer {DistributedNotificationCenter.default().removeObserver(observer)}}

    private func bounds(_ id:CGDirectDisplayID)->CGRect? {
        if let source=PadMirror.target(id) {return CGDisplayBounds(source)}
        guard id != 0,CGDisplayIsActive(id) != 0,CGDisplayIsBuiltin(id)==0,CGDisplayIsMain(id)==0,
              CGDisplayIsInMirrorSet(id)==0,CGDisplayVendorNumber(id)==0x4D45,
              CGDisplayModelNumber(id)==0x0606,CGDisplaySerialNumber(id)==0x06060307 else{return nil}
        let b=CGDisplayBounds(id)
        return b.width>2 && b.height>2 ? b:nil
    }
    func handle(_ t:Touch,displayID:CGDirectDisplayID){
        let time=now
        queue.async{ [self] in
            // USB actions 5…8 are already classified. Do not route a pan-only
            // press to a tap, long press, mouse drag or keyboard shortcut.
            let classified=(5...8).contains(t.action)
            let action=classified ? t.action-5:t.action
            if action==0 {
                options=TouchOptions.load()
                guard options.mode != .off else {return}
                let allowed=CGPreflightPostEventAccess() || AXIsProcessTrusted()
                if permitted != allowed {Log.info(allowed ? "touch input ready":"touch permission required")}
                permitted=allowed
            }
            guard options.mode != .off else{return}
            guard permitted,let b=bounds(displayID) else{reset();return}
            if action==3 && classified && panOnly && displayID==activeID && b==area && motion.idle {
                if speed != .zero {endWheel(cancelled:true);speed = .zero;restorePointer()}
                return
            }
            guard action==0 || (displayID==activeID && b==area && !motion.idle && classified==panOnly) else{
                if !motion.idle {reset()}
                return
            }
            if t.action==4 {
                if t.pointerCount==2 {motion.detail(x:t.x,y:t.y)}
                return
            }
            let point=CGPoint(x:min(b.maxX-1,b.minX+CGFloat(t.x)/65535*b.width),
                              y:min(b.maxY-1,b.minY+CGFloat(t.y)/65535*b.height))
            guard b.contains(point) else {reset();return}
            switch action {
            case 0:
                guard t.pointerCount==1 else{reset();return}
                let catching = displayID==activeID && b==area && speed.length>135
                endWheel(cancelled:true)
                if !motion.idle {reset()} else {restorePointer()}
                sequence+=1
                speed = .zero
                activeID=displayID;area=b
                panOnly=classified
                let manual=options.mode == .mouse
                if classified && manual {reset();return}
                motion.menuInterval=options.delay.seconds
                motion.allowMomentum=options.momentum
                tookOver=false
                // No pointer is borrowed for native contacts or window-directed
                // scrolling. Remember the exact screen and point, including
                // fractional coordinates, only for the compatibility fallback.
                if options.restorePointer || classified,var cursor=CGEvent(source:nil)?.location {
                    // Another down can arrive before WindowServer consumes
                    // the queued return at the end of a rapid tap or flick.
                    if let r=returning,now<=r.until,(cursor-r.from).length<3 {cursor=r.to}
                    returning=nil
                    var id:CGDirectDisplayID=0,count:UInt32=0
                    if CGGetDisplaysWithPoint(cursor,1,&id,&count) == .success,count>0 {
                        homeDisplay=id; homeArea=CGDisplayBounds(id); homePoint=cursor
                    }
                }
                zoomDelta=0;commandAt=0;actionUnsupported=false
                motion.down(point,time:time,manual:manual,scale:max(b.width,b.height)/2880,draggable:false,catching:catching)
                if classified {
                    motion.mode = .scroll
                    dispatch([.beginPan(point)])
                    return
                }
                let token=sequence
                if manual {
                    DispatchQueue.main.async{TouchOverlay.shared.dismiss()}
                    post(.mouseMoved,point)
                }
                else {
                    let flash = !tabletFeedback
                    DispatchQueue.main.async{
                        TouchOverlay.shared.down(point,on:displayID,area:b,feedback:flash)
                    }
                    targetQueue.async{ [weak self] in
                        let draggable=TouchTargets.isDraggable(point)
                        guard draggable,let self else{return}
                        self.queue.async{
                            if token==self.sequence && self.motion.mode == .waiting {self.motion.dragTarget=true}
                        }
                    }
                }
                if !manual && options.holdHint {
                    queue.asyncAfter(deadline:.now()+FingerMotion.holdBeforeDrag){ [weak self] in
                        guard let self,token==self.sequence,self.motion.mode == .waiting,!self.motion.windowScrollOnly else{return}
                        let remaining=self.motion.menuInterval-(self.now-self.motion.started)
                        guard remaining>0.04 else{return}
                        DispatchQueue.main.async {
                            TouchOverlay.shared.progress(point,on:displayID,area:b,duration:remaining)
                        }
                    }
                }
                queue.asyncAfter(deadline:.now()+motion.menuInterval){ [weak self] in
                    guard let self,token==self.sequence,self.motion.mode == .waiting else{return}
                    guard self.bounds(self.activeID)==self.area else{self.reset();return}
                    let events=self.motion.expire(time:self.now)
                    DispatchQueue.main.async{TouchOverlay.shared.finishHold()}
                    self.dispatch(events)
                }
            case 1:
                let waiting=motion.mode == .waiting
                let events=motion.move(point,count:t.pointerCount,time:time)
                if waiting && motion.mode != .waiting {DispatchQueue.main.async{TouchOverlay.shared.finishHold()}}
                dispatch(events)
            case 2:
                DispatchQueue.main.async{TouchOverlay.shared.finishHold()}
                let events=motion.up(point,time:time)
                dispatch(events)
                if time-lastPrint>0.20 {
                    lastPrint=time
                    Log.info("touch actions: taps=\(taps) drags=\(drags) long-press=\(holds) scroll=\(pans) coast=\(coasts) zoom=\(pinches) rotate=\(turns)")
                }
            default:reset()
            }
        }
    }
    private var lastGesture = -1.0
    private var gestureTicket:DispatchWorkItem?
    func handleGesture(_ t:Touch,displayID:CGDirectDisplayID,reply:@escaping (Data)->Void){
        let arrived=now
        queue.async { [self] in
            guard GestureOptions.valid(t.action,t.pointerId,t.pointerCount),arrived-lastGesture>0.19,
                  now-arrived<0.4,let b=bounds(displayID) else{return}
            reset()
            options=TouchOptions.load()
            guard options.gesturesEnabled else{return}
            guard let command=options.gestures.resolve(t.action,t.pointerId,t.pointerCount) else {
                reply(options.gestureNotice(4));return
            }
            guard CGPreflightPostEventAccess() || AXIsProcessTrusted() else{
                reply(options.gestureNotice(5));return
            }
            let p=CGPoint(x:b.minX+CGFloat(t.x)/65535*(b.width-1),y:b.minY+CGFloat(t.y)/65535*(b.height-1))
            guard b.contains(p) else{return}
            lastGesture=arrived
            let token=DispatchWorkItem{}
            gestureTicket=token
            let snapshot=options
            DispatchQueue.main.async {
                guard !token.isCancelled,ProcessInfo.processInfo.systemUptime-arrived<0.5,
                      TouchOverlay.valid(displayID,b),TouchTargets.unlocked,
                      TouchOptions.load()==snapshot else{return}
                let result=TouchTargets.tablet(command,at:p,button:t.action==10,display:displayID,area:b)
                reply(snapshot.gestureNotice(result,command))
            }
        }
    }
    func cancelGesture(){
        queue.sync{reset()}
        DispatchQueue.main.async{TouchTargets.endSwitcher()}
    }
    private func reset(){
        gestureTicket?.cancel();gestureTicket=nil
        sequence+=1
        DispatchQueue.main.async{TouchOverlay.shared.dismiss()}
        panOnly=false
        endWheel(cancelled:true)
        let events=motion.stop(time:now,cancelled:true)
        speed = .zero
        // A cancelled drag must release the button even if its screen vanished.
        for event in events {
            if case .endDrag(let p)=event {
                if tookOver,let current=CGEvent(source:nil)?.location {post(.leftMouseUp,current)}
                else if bounds(activeID)==area {post(.leftMouseUp,p)}
                else if let current=CGEvent(source:nil)?.location {post(.leftMouseUp,current)}
            }
        }
        restorePointer()
        activeID=0;area = .zero
        lastTap=0;remainder = .zero
    }
    private func dispatch(_ intents:[FingerMotion.Intent]){
        for event in intents {
            switch event {
            case .tap(let p):
                if motion.direct,options.windowButtons,let controls=TouchTargets.controls(at:p,area:area) {
                    let id=activeID,rect=area
                    lastTap=0
                    DispatchQueue.main.async{TouchOverlay.shared.show(controls,on:id,area:rect)}
                    continue
                }
                guard bounds(activeID)==area else{reset();return}
                taps+=1
                let t=now
                let quick=t-lastTap<Double(Config.doubleTapMs)*0.001 && (p-lastTapPoint).length<motion.slop*3.5
                clicks=quick && clicks<3 ? clicks+1:1
                lastTap=t;lastTapPoint=p
                post(.mouseMoved,p)
                post(.leftMouseDown,p,clicks:clicks)
                post(.leftMouseUp,p,clicks:clicks)
            case .context(let p):
                lastTap=0;holds+=1
                post(.mouseMoved,p)
                post(.rightMouseDown,p,button:.right)
                post(.rightMouseUp,p,button:.right)
                restorePointer()
            case .beginDrag(let p):
                lastTap=0;drags+=1
                post(.mouseMoved,p);post(.leftMouseDown,p)
            case .drag(let p):post(.leftMouseDragged,p)
            case .endDrag(let p):post(.leftMouseUp,p)
            case .beginPan(let p):
                endWheel(cancelled:true)
                pans+=1;lastTap=0;remainder = .zero
                anchor=p
                wheelTarget=WheelTarget.resolve(p)
                if motion.windowScrollOnly && wheelTarget==nil {reset();return}
            case .pan(let delta):feedPan(panOnly ? CGPoint(x:0,y:delta.y):delta)
            case .endPan(let v):
                panClock?.cancel();panClock=nil
                flushPan()
                speed=panOnly ? CGPoint(x:0,y:v.y):v
                if speed.length>0 {
                    coasts+=1;coastAt=now;tickAt=coastAt
                    scheduleStep(sequence)
                } else {
                    endWheel(cancelled:false)
                }
            case .pinch(let p,let ratio):
                zoomDelta+=log(ratio)
                let step=log(1.14)
                guard abs(zoomDelta)>=step,now-commandAt>0.105,!actionBusy else{continue}
                let direction=zoomDelta>0 ? 1:-1
                zoomDelta-=Double(direction)*step
                document(p,zoom:direction)
            case .turn(let p,let direction):document(p,rotate:direction)
            case .desktops(let p,let direction):
                lastTap=0
                if options.overview && (direction==1 || direction==2) {
                    let id=activeID,rect=area
                    targetQueue.async { [weak self] in
                        guard let self,self.bounds(id)==rect,rect.contains(p) else{return}
                        TouchTargets.overview(p,direction:direction)
                    }
                }
            case .end:
                if speed == .zero {restorePointer()}
            }
        }
    }
    private func document(_ p:CGPoint,zoom:Int=0,rotate:Int=0){
        guard !actionBusy,!actionUnsupported else{return}
        commandAt=now;actionBusy=true
        let id=activeID,b=area,token=sequence
        targetQueue.async{ [weak self] in
            guard let self else{return}
            let result:TouchTargets.CommandResult=self.bounds(id)==b ? TouchTargets.document(p,zoom:zoom,rotate:rotate):.unavailable
            self.queue.async{
                self.actionBusy=false
                if result == .performed {
                    if zoom != 0 {self.pinches+=1} else {self.turns+=1}
                }else if self.sequence==token,self.bounds(id)==b {
                    self.actionUnsupported=true
                    let name=zoom != 0 ? "缩放":"旋转"
                    let hint=result == .notFocused ? "请先轻点要"+name+"的窗口" : "当前窗口没有可用的"+name+"命令"
                    DispatchQueue.main.async {TouchOverlay.shared.explain(hint,on:id,area:b)}
                }
            }
        }
    }
    private func stillAtTarget()->Bool{
        if wheelTarget != nil {return !tookOver}
        guard let lastPointer,let pos=CGEvent(source:nil)?.location else{return false}
        return (pos-lastPointer).length<3
    }
    private func restorePointer(){
        defer{homePoint=nil;lastPointer=nil}
        guard !tookOver,let original=homePoint,let lastPointer,
              CGDisplayIsActive(homeDisplay) != 0,CGDisplayBounds(homeDisplay)==homeArea,
              homeArea.contains(original) else{return}
        // Queue the tagged return behind mouseUp on the same event tap.
        // A warp can race the pending click and round a fractional origin.
        returning=(lastPointer,original,now+0.045)
        post(.mouseMoved,original)
    }
    // Feed only measured displacement. Spread a burst across short intervals
    // without extrapolation, and consume the residue before switching phases.
    private func feedPan(_ delta:CGPoint){
        let start=panClock==nil
        lastDelta=now
        if delta.x*pending.x < 0 || delta.y*pending.y < 0 {flushPan()}
        pending=pending+delta
        guard start else{return}
        let token=sequence
        let timer=DispatchSource.makeTimerSource(flags:.strict,queue:queue)
        panClock=timer
        let step=DispatchTimeInterval.nanoseconds(1_000_000_000/288)
        timer.schedule(deadline:.now()+step,repeating:step,leeway:.microseconds(100))
        timer.setEventHandler { [weak self] in
            guard let self,token==self.sequence else{return}
            if self.pending == .zero {
                if self.now-self.lastDelta>0.040 {self.panClock?.cancel();self.panClock=nil}
                return
            }
            guard self.bounds(self.activeID)==self.area else{self.reset();return}
            if self.now-self.lastDelta>0.016 || self.pending.length<0.7 {
                self.flushPan()
            }else{
                let part=self.pending*0.36
                self.pending=self.pending-part
                self.wheel(part)
            }
        }
        timer.resume()
        let first=pending*0.65
        pending=pending-first
        wheel(first)
    }
    private func flushPan(){
        let tail=pending
        pending = .zero
        if tail != .zero {wheel(tail)}
    }
    private func scheduleStep(_ token:Int) {
        let timer=DispatchSource.makeTimerSource(flags:.strict,queue:queue)
        coastClock=timer
        let interval=DispatchTimeInterval.nanoseconds(1_000_000_000/288)
        timer.schedule(deadline:.now()+interval,repeating:interval,leeway:.microseconds(120))
        timer.setEventHandler { [weak self] in
            guard let self,self.sequence==token,self.speed != .zero else{return}
            let t=self.now,dt=t-self.tickAt
            guard dt<0.075,t-self.coastAt<FingerMotion.maximumMotion,self.speed.length>29,
                  self.bounds(self.activeID)==self.area,self.stillAtTarget(),
                  !CGEventSource.buttonState(.combinedSessionState,button:.left),
                  !CGEventSource.buttonState(.combinedSessionState,button:.right) else{
                self.endWheel(cancelled:false)
                self.speed = .zero;self.restorePointer();return
            }
            self.tickAt=t
            let decay=4.4
            let loss=exp(-decay*dt)
            self.wheel(self.speed*((1-loss)/decay))
            self.speed=self.speed*loss
        }
        timer.resume()
    }
    private func endWheel(cancelled:Bool){
        panClock?.cancel();panClock=nil;pending = .zero
        coastClock?.cancel();coastClock=nil
        defer {scrolling=false;wheelTarget=nil}
        guard scrolling,bounds(activeID)==area else{return}
        postWheel(0,0,phase:cancelled ? .cancelled:.ended)
    }
    private func wheel(_ change:CGPoint){
        let d=change*options.scrollMultiplier+remainder
        let x=d.x.rounded(.towardZero),y=d.y.rounded(.towardZero)
        remainder=CGPoint(x:d.x-x,y:d.y-y)
        guard x != 0 || y != 0 else{return}
        postWheel(Int32(x),Int32(y),phase:scrolling ? .changed:.began)
        scrolling=true
    }
    // Padside integrates its own deceleration. Keep it in the same precise
    // sequence so AppKit doesn't discard or re-integrate momentum packets.
    // Start exactly once and finish on rest, new contact or disconnect.
    private func postWheel(_ x:Int32,_ y:Int32,phase:CGScrollPhase){
        guard area.contains(anchor),
              let e=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,
                            wheel1:y,wheel2:x,wheel3:0) else{return}
        e.location=anchor
        e.setIntegerValueField(.eventSourceUserData,value:TouchOptions.tabletPointerMarker)
        e.setIntegerValueField(.scrollWheelEventIsContinuous,value:1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase,value:Int64(phase.rawValue))
        if let wheelTarget {
            wheelTarget.send(e)
        } else if !tookOver {
            e.post(tap:.cghidEventTap)
            lastPointer=anchor
        }
    }
    private func post(_ kind:CGEventType,_ p:CGPoint,button:CGMouseButton = .left,clicks:Int=1){
        guard let e=CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:p,mouseButton:button) else{return}
        e.setIntegerValueField(.mouseEventClickState,value:Int64(clicks))
        e.setIntegerValueField(.eventSourceUserData,value:TouchOptions.tabletPointerMarker)
        e.post(tap:.cghidEventTap)
        lastPointer=p
    }
}

// CGEvent.post at the HID/session tap moves the shared pointer even for a
// wheel-only packet. Bind one AppKit event to the window at the start of
// the pan, then deliver its pixel deltas to that window for the whole pan.
private struct WheelTarget {
    let pid:pid_t
    let event:CGEvent
    private final class ResultBox {var value:WheelTarget?}
    static func resolve(_ p:CGPoint)->Self? {
        // AppKit hit testing belongs on the main thread. Bound this one-time
        // lookup so shutdown cannot wait on the input queue indefinitely.
        if Thread.isMainThread {return lookup(p)}
        let ready=DispatchSemaphore(value:0)
        let resultBox=ResultBox()
        let item=DispatchWorkItem {resultBox.value=lookup(p);ready.signal()}
        DispatchQueue.main.async(execute:item)
        guard ready.wait(timeout:.now()+0.012) == .success else{item.cancel();return nil}
        return resultBox.value
    }
    private static func lookup(_ p:CGPoint)->Self? {
        let height=CGDisplayBounds(CGMainDisplayID()).height
        let number=NSWindow.windowNumber(at:CGPoint(x:p.x,y:height-p.y),belowWindowWithWindowNumber:0)
        guard number>0,let id=CGWindowID(exactly:number),
              let rows=CGWindowListCopyWindowInfo(.optionIncludingWindow,id) as? [[String:Any]],
              let row=rows.first,let pid=row[kCGWindowOwnerPID as String] as? pid_t,pid>1,pid != getpid(),
              let rect=row[kCGWindowBounds as String] as? [String:Any],
              let box=CGRect(dictionaryRepresentation:rect as CFDictionary),box.contains(p) else{return nil}
        // For a foreign window the sender has no NSWindow. AppKit flips the
        // point about the primary screen, then the receiver uses its own bounds.
        let local=CGPoint(x:p.x-box.minX,y:height-(p.y-box.minY))
        guard let ev=NSEvent.mouseEvent(with:.mouseMoved,location:local,modifierFlags:[],
              timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:number,context:nil,
              eventNumber:0,clickCount:0,pressure:0)?.cgEvent else{return nil}
        ev.type = .scrollWheel
        ev.setIntegerValueField(.eventSourceUserData,value:TouchOptions.tabletPointerMarker)
        ev.setIntegerValueField(.scrollWheelEventIsContinuous,value:1)
        return Self(pid:pid,event:ev)
    }
    func send(_ wheel:CGEvent){
        guard let e=event.copy() else{return}
        e.timestamp=wheel.timestamp
        for field:CGEventField in [.scrollWheelEventDeltaAxis1,.scrollWheelEventDeltaAxis2,
                     .scrollWheelEventPointDeltaAxis1,.scrollWheelEventPointDeltaAxis2,
                     .scrollWheelEventFixedPtDeltaAxis1,.scrollWheelEventFixedPtDeltaAxis2,
                     .scrollWheelEventScrollPhase] {
            e.setIntegerValueField(field,value:wheel.getIntegerValueField(field))
        }
        e.postToPid(pid)
    }
}
