import AppKit
import CoreGraphics
import CoreMedia
import Foundation

/// Ties it together for `macextend run`: phone connects → display + capture + encoder start;
/// RESIZE → reconfigure; disconnect → stop streaming, briefly retain the display for a reconnect.
/// All state changes happen on `queue`.
final class Session: ServerDelegate {
    private let config: Config
    private let server: Server
    private let display: VirtualDisplay
    private let capturer = Capturer()
    private let injector: InputInjector?
    private var mouseObservers:[Any]=[]
    private var gestureObservers:[NSObjectProtocol]=[]
    private func watchGestures(){
        let center=DistributedNotificationCenter.default()
        for name in [TouchOptions.changed,TouchOptions.testGestures] {
            let token=center.addObserver(forName:name,object:nil,queue:nil){[weak self] _ in
                self?.queue.async{[weak self] in
                    guard let self,connected,hasHello,encoder != nil else{return}
                    let status:UInt8=name==TouchOptions.testGestures ? 7:0
                    server.send(encodeMessage(.pong,TouchOptions.load().gestureNotice(status)),to:connection)
                }
            }
            gestureObservers.append(token)
        }
    }
    private let queue = DispatchQueue(label: "macextend.session")
    private var mirror:PadMirror?
    private let receipt=ModeReceipt()
    private var encoder: Encoder?
    private var streamEncoder: StreamEncoder?
    private var activity: NSObjectProtocol?
    private var codec = Codec.h264
    private var phoneSize = (width: 0, height: 0, dpi: 0)
    private var receiverLimit = 144
    private var fps = 144
    private var wirelessRate = 0
    private var linkTier:UInt8 = 0
    private var removal: DispatchWorkItem?
    private var connection: UInt64 = 0
    private var connected = false
    private var hasHello = false

    private func validDimensions(_ width: Int, _ height: Int, _ dpi: Int) -> Bool {
        PadPanel(width:width,height:height,dpi:dpi) != nil
    }

    init(config: Config) {
        self.config = config
        server = Server(port: config.port)
        display = VirtualDisplay(name: config.name, hiDPI: config.hiDPI, scale: config.scale, hz:config.fps, nativePoints:config.nativePoints, sizing:config.sizing)
        injector = config.input ? InputInjector() : nil
        if config.input {
            watchGestures()
            capturer.touchAware=true
            // Local and global monitors are disjoint. No keys, click history
            // or coordinates are recorded. Ignore our own compatibility events.
            let moves:NSEvent.EventTypeMask=[.mouseMoved,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged]
            let moved:(NSEvent)->Void={ [weak injector,weak capturer] event in
                guard let e=event.cgEvent,
                      e.getIntegerValueField(.eventSourceUserData) != TouchOptions.tabletPointerMarker,
                      event.deltaX != 0 || event.deltaY != 0 else{return}
                injector?.mouseResumed()
                capturer?.pointer(e.location)
            }
            if let g=NSEvent.addGlobalMonitorForEvents(matching:moves,handler:moved){mouseObservers.append(g)}
            if let l=NSEvent.addLocalMonitorForEvents(matching:moves,handler:{moved($0);return $0}){
                mouseObservers.append(l)
            }
        }else { Log.info("touch input disabled (--no-input)") }
        server.delegate = self
    }

    deinit {for observer in mouseObservers {NSEvent.removeMonitor(observer)}}

    func start() throws {
        try server.start()
    }

    /// Ctrl+C / SIGTERM: tell the phone, stop everything, remove the display.
    /// Never blocks for long: waits at most 2 s for the stream to stop, then removes the display anyway.
    func shutdown() {
        gestureObservers.forEach{DistributedNotificationCenter.default().removeObserver($0)}
        gestureObservers.removeAll()
        if server.hasClient { server.send(encodeMessage(.bye)) }
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in stopStream(); done.signal() }
        _ = done.wait(timeout: .now() + 2)
        let flushed = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { [server] in server.flush(); flushed.signal() }
        _ = flushed.wait(timeout: .now() + 1)
        onMain { display.destroy() }
    }

    // MARK: ServerDelegate (called on the reader thread)

    func clientConnected(_ connection:UInt64) {
        queue.async { [self] in
            self.connection = connection
            connected = true
            hasHello = false
            removal?.cancel()
            removal = nil
        }
    }

    func clientDisconnected() {
        queue.async { [self] in
            connected = false
            stopStream()
            let grace = wirelessRate > 0 ? Config.wirelessGraceSeconds : Config.reconnectGraceSeconds
            let work = DispatchWorkItem { [self] in
                guard !connected else { return }
                Log.info("no reconnect within \(Int(grace)) s: removing display")
                onMain { display.destroy() }
            }
            removal = work
            queue.asyncAfter(deadline: .now() + grace, execute: work)
        }
    }

    func received(_ message: Incoming) {
        switch message {
        case .touch(let raw):
            queue.async { [self] in
                let t:Touch
                if let mirror {
                    guard mirror.valid,TouchTargets.unlocked,
                          let size=mirror.sourceSize,let fit=MirrorFit(source:size,width:phoneSize.width,height:phoneSize.height),
                          let mapped=fit.map(raw) else{
                        injector?.cancelGesture()
                        return
                    }
                    t=mapped
                }else{t=raw}
                if GestureOptions.valid(t.action,t.pointerId,t.pointerCount) {
                    guard connected,hasHello,encoder != nil,display.displayID != 0,let injector else{return}
                    let destination=connection
                    capturer.pointer(nil)
                    injector.handleGesture(t,displayID:display.displayID){[weak self] payload in
                        self?.server.send(encodeMessage(.pong,payload),to:destination)
                    }
                    return
                }
                guard connected,hasHello,encoder != nil,display.displayID != 0,t.pointerCount <= 10,
                      t.action <= 4 || (wirelessRate==0 && (5...8).contains(t.action) && t.pointerCount==1) else {return}
                // Action 8 also precedes a native USB contact to stop any coast.
                if t.action==0 || t.action==5 || t.action==8 {capturer.pointer(nil)}
                injector?.handle(t, displayID: display.displayID)
            }
        case .presentation(let values):
            queue.async { [self] in
                guard connected,hasHello else{return}
                server.report(presentation:values,connection:connection)
            }
        case .ping(let t): server.send(pongMessage(t))
        case .linkQuality(let tier):
            queue.async { [self] in
                guard connected,hasHello,wirelessRate>0,linkTier != tier,let encoder else{return}
                linkTier=tier
                let rate=config.videoRate(wireless:wirelessRate,tier:tier)
                capturer.queue.async { [weak encoder] in encoder?.adapt(to:rate) }
            }
        case .keyframeRequest:
            queue.async { [self] in
                Log.info("keyframe requested by phone")
                encoder?.requestKeyframe()
                capturer.redeliverLast()
            }
        case .hello(let h): queue.async { [self] in hello(h) }
        case .resize(let w, let h, let dpi): queue.async { [self] in resize(w, h, dpi) }
        }
    }

    // MARK: Session logic (on queue)

    private func hello(_ h: Hello) {
        Log.info("HELLO: protocol \(h.version), \(h.width)x\(h.height) px, \(h.dpi) dpi, max \(h.maxFps) fps, codecs \(h.codecMask & 2 != 0 ? "hevc+" : "")\(h.codecMask & 1 != 0 ? "h264" : "")")
        guard connected && !hasHello && h.supported else {
            Log.error("unsupported protocol version \(h.version); sending BYE")
            server.send(encodeMessage(.bye), to:connection)
            server.dropClient(connection)
            return
        }
        hasHello = true
        // The optional receiver draws its own contact feedback at tablet vsync.
        injector?.setTabletFeedback(h.version==2 || h.codecMask==2 || h.codecMask==0x82)
        codec = (h.codecMask & 2 != 0 && (config.codec != .h264 || h.codecMask & 1 == 0)) ? .hevc : .h264
        if config.codec == .hevc && h.codecMask & 2 == 0 { Log.info("phone has no HEVC decoder: using h264") }
        linkTier=0
        wirelessRate=h.wirelessRate
        receiverLimit=min(config.fps,h.maxFps)
        let updateMode=display.requestedHz != receiverLimit || phoneSize.dpi != h.dpi
        onMain { display.requestHz(receiverLimit) }
        if wirelessRate > 0 { server.useWirelessReadTimeout(connection) }
        phoneSize = (h.width, h.height, h.dpi)
        if display.displayID != 0 && (updateMode || (h.width, h.height) != lastExtendedSize) {
            guard onMain({ display.resize(widthPx: h.width, heightPx: h.height, dpi: h.dpi) }) else { return fatal("resize failed") }
        } else if display.displayID == 0 {
            guard onMain({ display.create(widthPx: h.width, heightPx: h.height, dpi: h.dpi) }) else { return fatal("cannot create virtual display") }
        }
        startStream()
    }

    private func resize(_ w: Int, _ h: Int, _ dpi: Int) {
        guard connected, hasHello, validDimensions(w,h,dpi), (w, h) != (phoneSize.width, phoneSize.height) else { return }
        Log.info("RESIZE: \(w)x\(h) px, \(dpi) dpi")
        // A rotation during duplication needs a fresh encoder but keeps
        // the same verified pair. Never silently change the display target.
        stopStream(keepMirror:true)
        phoneSize = (w, h, dpi)
        if mirror != nil {startStream();return}
        guard onMain({ display.resize(widthPx: w, heightPx: h, dpi: dpi) }) else { return fatal("resize failed") }
        startStream()
    }

    private func startStream() {
        let target = display.displayID
        if let mirror {
            guard wirelessRate>0,mirror.pad==target,mirror.valid,TouchTargets.unlocked,
                  CGPreflightScreenCaptureAccess() else{return fatal("Mirrored screen unavailable")}
        }else if !PadMirror.standalone(target) {
            return fatal("Expected an independent MorkSidePad screen. No screen was captured.")
        }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess() // shows the macOS prompt / adds MacExtend to the list
            Log.error("""
                Screen Recording is not granted to MorkSidePad.app.
                  System Settings → Privacy & Security → Screen & System Audio Recording → turn on MorkSidePad,
                  then start again (macOS only applies it to a fresh launch).
                """)
            server.send(encodeMessage(.bye), to:connection)
            server.flush()
            onMain { display.destroy() }
            exit(1)
        }
        if mirror==nil {lastExtendedSize=(phoneSize.width,phoneSize.height)}
        let actualHz = Int(display.currentHz.rounded())
        fps = receiverLimit
        server.report(viewport:[phoneSize.width,phoneSize.height,phoneSize.dpi],connection:connection)
        if actualHz > 0 { fps = min(fps,actualHz) }
        let rate = config.videoRate(wireless:wirelessRate,tier:linkTier)
        let w = phoneSize.width & ~1, h = phoneSize.height & ~1 // encoders want even sizes
        guard let enc = Encoder(codec: codec, width: w, height: h, fps: fps, bitrateMbps: rate) else {
            return fatal("cannot create \(codec.rawValue) encoder")
        }
        let hevc = codec == .hevc, codec = codec
        let destination = connection
        var lastConfig: Data? // per stream: a new stream always re-sends CONFIG
        enc.onOutput = { [weak self, weak enc] sb, captureTime in
            guard let self, let fmt = sb.formatDescription else { return }
            let key = AnnexB.isKeyframe(sb)
            if key, let ps = AnnexB.parameterSets(fmt, hevc: hevc), ps != lastConfig {
                lastConfig = ps
                server.send(configMessage(codec: codec, width: w, height: h, parameterSets: ps), to:destination)
                if injector != nil {
                    server.send(encodeMessage(.pong,TouchOptions.load().gestureNotice()),to:destination)
                }
                Log.info("CONFIG sent: \(codec.rawValue) \(w)x\(h), \(ps.count) bytes of parameter sets")
            }
            guard lastConfig != nil,
                  let au = AnnexB.accessUnit(sb, nalLengthSize: AnnexB.nalLengthSize(fmt, hevc: hevc)) else { return }
            let pts = UInt64(max(0, captureTime.seconds) * 1_000_000)
            if !server.sendFrame(frameMessage(keyframe: key, ptsMicros: pts, accessUnit: au), keyframe: key, to:destination) {
                enc?.requestKeyframe() // dropped a frame: next one must be a keyframe to recover
            }else if key,let ack=receipt.take(destination){
                server.send(ack,to:destination)
            }
        }
        encoder = enc
        // Keep interactive capture at normal scheduling priority even while
        // the controller's settings are hidden. Do not prevent system sleep.
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                                                            reason: "副屏实时视频")
        }
        bindEncoder(enc)
        if !beginCapture() {
            Log.error("capture failed. Is Screen Recording granted to MorkSidePad.app? (System Settings → Privacy & Security)")
            server.dropClient(connection)
        }
    }

    private func bindEncoder(_ enc:Encoder) {
        let flow = StreamEncoder(enc, on: capturer.queue)
        streamEncoder = flow
        capturer.queue.sync {
            capturer.onFrame = { [weak flow] pb, pts in flow?.accept(pb, pts) }
        }
    }

    private func beginCapture()->Bool {
        let target=display.displayID
        if let mirror {
            guard mirror.pad==target,mirror.valid,TouchTargets.unlocked else{return false}
        }else if !PadMirror.standalone(target){return false}
        let displayID=mirror?.source ?? target
        let destination=connection,w=phoneSize.width & ~1,h=phoneSize.height & ~1
        encoder?.requestKeyframe()
        return blocking { [capturer, fps, server, mirror] in
            try await capturer.start(displayID:displayID,width:w,height:h,fps:fps,mirror:mirror) { [weak server] in
                server?.dropClient(destination)
            }
        }
    }

    // Reached exclusively via the controller's stdin pipe. The wire parser
    // accepts neither a mirror request nor an arbitrary display identifier.
    func switchDisplay(source:UInt16,mirrored:Bool) {
        queue.async { [self] in
            guard connected,hasHello,wirelessRate>0,let encoder,let injector,
                  server.matches(connection,source:source) else{return}
            func report(_ result:UInt8){
                server.send(Data([0x8c,0,0,0,2,mirror==nil ? 0:1,result]),to:connection)
            }
            guard TouchOptions.load().gesturesEnabled,TouchTargets.unlocked,
                  CGPreflightScreenCaptureAccess() else{return report(7)}
            guard mirrored != (mirror != nil) else{return report(3)}
            let target=display.displayID
            guard var pair=mirror ?? PadMirror(target),pair.pad==target else{return report(7)}
            injector.cancelGesture()
            _ = blocking { [capturer] in await capturer.stop() }
            PadMirror.select(nil)
            // Discard the old waiting frame and finish all in-flight callbacks
            // before a new keyframe can acknowledge the display transition.
            capturer.queue.sync {
                capturer.onFrame=nil
                streamEncoder?.close()
            }
            encoder.flush()
            bindEncoder(encoder)
            guard server.matches(connection,source:source) else{return}
            if mirrored && TouchTargets.unlocked && pair.enter() {
                mirror=pair
                guard server.matches(connection,source:source) else{return}
                receipt.arm(connection,mirrored:true,result:1)
                guard beginCapture(),pair.valid else{return fatal("Could not start verified mirror")}
                PadMirror.select(pair)
                return
            }
            // Also roll back a partially completed entry. If the independent
            // display cannot be proved, close this stream instead of guessing.
            guard pair.leave() else{return fatal("Could not restore Pad display")}
            guard server.matches(connection,source:source) else{return}
            let w=phoneSize.width,h=phoneSize.height,dpi=phoneSize.dpi
            if !mirrored && (w,h) != lastExtendedSize {
                guard onMain({display.resize(widthPx:w,heightPx:h,dpi:dpi)}) else{return fatal("Cannot restore Pad size")}
                lastExtendedSize=(w,h)
            }
            mirror=nil
            receipt.arm(connection,mirrored:false,result:mirrored ? 3:1)
            guard beginCapture() else{return fatal("Could not resume Pad capture")}
        }
    }

    private var lastExtendedSize=(0,0)
    private func stopStream(keepMirror:Bool=false) {
        injector?.cancelGesture()
        _ = blocking { [capturer] in await capturer.stop() }
        capturer.queue.sync {
            capturer.onFrame = nil
            streamEncoder?.close()
        }
        streamEncoder = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        encoder?.invalidate()
        encoder = nil
        if !keepMirror {_ = receipt.take(connection)}
        if !keepMirror,let mirror {
            PadMirror.select(nil)
            if !mirror.leave() || lastExtendedSize != (phoneSize.width,phoneSize.height) {
                onMain {display.destroy()}
            }
            self.mirror=nil
        }
    }

    private func fatal(_ message: String) {
        Log.error(message)
        server.send(encodeMessage(.bye), to:connection)
        server.dropClient(connection)
    }

    /// VirtualDisplay work runs on the main thread (it spins the main run loop while waiting).
    @discardableResult
    private func onMain<T>(_ work: () -> T) -> T { Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work) }
}

/// Runs async work to completion from a plain thread. Returns false if it threw.
func blocking(_ work: @escaping () async throws -> Void) -> Bool {
    let done = DispatchSemaphore(value: 0)
    var ok = true
    Task {
        do { try await work() } catch { Log.error("\(error.localizedDescription)"); ok = false }
        done.signal()
    }
    done.wait()
    return ok
}
