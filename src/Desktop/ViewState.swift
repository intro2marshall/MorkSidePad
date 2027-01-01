import AppKit
import ServiceManagement

extension Coordinator {
    @MainActor func viewState()->[String:Any] {
        let live=model.live, options=model.options, gestures=options.gestures
        let wireless=model.wireless, trial=model.trial, flick=model.flick
        let prefs=UserDefaults.standard
        func flag(_ name:String,_ initial:Bool)->Bool {prefs.object(forKey:name) as? Bool ?? initial}
        let pairing:[String:Any]=workbench ? [:]:wifiPairSnapshot
        var state:[String:Any]=[
            "phase":String(describing:phase),"awaitingUSB":awaitingUSB,
            "device":live.wireless ? (pairing["pairName"] as? String).flatMap{$0.isEmpty ? nil:$0} ?? "Android 平板" : usbTablet?.name ?? "Android 平板",
            "host":LANEnrollment.computerLabel,
            "wireless":live.wireless,"mirrored":live.mirrored,"enhanced":live.enhanced,
            "paced":live.paced,"busy":live.busy || wireless.busy || attaching || cleaning,
            "touchReady":live.touchReady,"systemInput":model.systemInput,
            "nextInput":!workbench && AXIsProcessTrusted(),"nextRecording":!workbench && CGPreflightScreenCaptureAccess(),
            "message":model.message ?? "","physical":live.physical,"points":live.points,"backing":live.backing,
            "edge":live.edge,"hz":live.hz,"scale":live.scale,"choices":live.choices,
            "rates":live.ready && !live.wireless ? usbTablet?.rates ?? []:[],
            "brightness":model.brightness,"warmth":model.warmth,
            "wifiStep":String(describing:wireless.step),"paired":wireless.paired,
            "waitingForUnlock":wireless.waitingForUnlock,"fastWifi":model.fastWifi,
            "mode":options.mode.rawValue,"delay":options.delay.rawValue,"scrollPercent":options.scrollPercent,
            "momentum":options.momentum,"holdHint":options.holdHint,
            "windowButtons":options.windowButtons,"restorePointer":options.restorePointer,
            "touchKeyboard":flag(PadTextField.preference,true),
            "keyboardSource":PadKeyboardLayout.onMac ? "mac":"tablet",
            "keyboardLayout":PadKeyboardLayout.preferred.rawValue,
            "precision":flag(TouchLayout.menuKey,TouchLayout.defaultMenu),
            "feedback":flag(TouchLayout.feedbackKey,TouchLayout.defaultFeedback),
            "fastScroll":flag(TouchLayout.scrollKey,true),"pacing":prefs.integer(forKey:TouchLayout.pacingKey)
        ]
        if #available(macOS 27,*) {state["systemTouchSupported"]=true}
        else {state["systemTouchSupported"]=false}
        state["wifiQuality"]=wireless.quality?.label
        if !workbench {state.merge(pairing){_,current in current}}
        if let air=model.air {
            state["airSummary"]=air.summary
            state["airLabel"]=air.label
            state["airDetail"]=air.detail
            if case .unavailable=air.step {state["airRetry"]=true}
        }
        if #available(macOS 27,*), !workbench {
            let wake=wakeSettings
            if !wake.changing {wake.refresh()}
            switch wake.status {
            case .enabled:state["wakeStatus"]="enabled"
            case .requiresApproval:state["wakeStatus"]="requiresApproval"
            case .notRegistered:state["wakeStatus"]="notRegistered"
            default:state["wakeStatus"]="notFound"
            }
            state["wakeBusy"]=wake.changing
            state["wakeFailed"]=wake.failed
        }
        state.merge([
            "trialPhase":String(describing:trial.phase),"trialNote":trial.note,
            "canEnable":trial.canEnable,"canRemember":trial.canRemember,"remembered":trial.remembered,"remembering":trial.remembering,
            "restoring":trial.restoring,"tunedReceiver":trial.tunedReceiver,"canScroll":trial.canScroll,
            "upgrade":trial.upgrade,"leaseState":model.gestureLease.state.rawValue,
            "leaseEnabled":model.gestureLease.enabled,"leaseSupported":usbTablet?.gestureEligible==true && !live.wireless,
            "gesturesEnabled":gestures.enabled,"style":gestures.style.rawValue,
            "up":gestures.up.rawValue,"down":gestures.down.rawValue,"spaces":gestures.spaces.rawValue,
            "gestureMask":gestures.mask,"macPinch":gestures.macPinch,"macSpread":gestures.macSpread,
            "macSwitcher":gestures.macSwitcher,"macEditing":gestures.macEditing,"padEditing":gestures.padEditing,
            "padSwitch":gestures.padSwitch,"padHome":gestures.padHome,"padSwitcher":gestures.padSwitcher
        ] as [String:Any]){_,current in current}
        state.merge([
            "flickSide":flick.side?.rawValue ?? "","flickArmed":flick.armed,"flickGranted":flick.granted,
            "flickTesting":flick.testing,"flickBusy":flick.busy || flick.changing,"flickManual":flick.manual,
            "flickConflict":flick.conflict,"flickRoute":flick.route != nil,"flickFeedback":flick.feedback,
            "flickError":flick.sensorError ?? "","flickEnabled":flick.enabled,"flickScope":flick.scope.rawValue,
            "playing":model.sound.playing,"soundStatus":model.sound.status,"soundEnabled":model.sound.enabled
        ] as [String:Any]){_,current in current}
        state["soundIssue"]=model.sound.issue?.message
        if let stats=model.stats, live.ready,Date().timeIntervalSince(lastStats)<5 {
            state["fps"]=stats.fps
            state["mbps"]=stats.mbps
            state["drops"]=stats.drops
            let p=stats.presentation
            if p.count==5 {
                let active=p[3],passive=p[0]-active
                state["sampleMs"]=p[0];state["touchMs"]=active
                state["presentedFps"]=1000*Double(p[1])/Double(p[0])
                state["presentedDrops"]=p[2]
                if active>=250 {state["touchFps"]=1000*Double(p[4])/Double(active)}
                if passive>=250 {state["coastFps"]=1000*Double(p[1]-p[4])/Double(passive)}
            }
        }
        return state
    }
}
