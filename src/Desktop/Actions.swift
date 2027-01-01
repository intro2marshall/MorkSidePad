import AppKit
import ServiceManagement

struct ControlIssue:Error {
    let message:String
    init(_ detail:String="该设置当前不可用"){message=detail}
}

// Validate again at the point of use. The WebView can be behind the active
// session after a reconnect, a display change, or a previous button press.
extension Coordinator {
    @MainActor func performControl(_ action:String,_ value:String)throws {
        guard !shuttingDown else{throw ControlIssue("正在退出")}
        let state=model.live
        let prefs=UserDefaults.standard
        let number=Int(value)
        func flag()throws->Bool {
            guard let result=Bool(value) else{throw ControlIssue("开关值无效")}
            return result
        }
        func integer(_ range:ClosedRange<Int>)throws->Int {
            guard let number,range.contains(number) else{throw ControlIssue("设置值超出范围")}
            return number
        }
        func requireReady()throws {
            guard state.ready,!state.busy,!attaching,!cleaning,!state.mirrored else{throw ControlIssue("请先连接独立扩展屏")}
        }
        if action=="userOpened" {userOpenedApp();return}
        if action=="windowHidden" {
            model.flick.endTest()
            model.trial.settingsClosed()
            SizeComparison.shared.hide()
            if pairRequest?.enrollment != nil {_=wifiPairAction("pairCancel","")}
            return
        }
        #if WORKBENCH
        if !["flickEnd","trialClosed","trialInspect","dismiss","resetTone","warmth","brightness","touchKeyboard","keyboardLayout","keyboardSource","precision","feedback","fastScroll","pacing","fastWifi"].contains(action) {
            throw ControlIssue("本次为隔离界面测试，不访问已配对设备")
        }
        #endif
        if wifiPairAction(action,value) {return}
        switch action {
        case "connect":connect()
        case "usb":connect(usbOnly:true)
        case "stop":stopConnection()
        case "receiver":try requireReady();showReceiver()
        case "wifi":connectWireless()
        case "returnUSB":returnToUSB()
        case "forgetWifi":forgetWireless()
        case "cancelWifi":cancelWireless()
        case "cancelUnlock":cancelUnlockWait()
        case "fastWifi":
            guard !model.wireless.usingLAN,!model.wireless.busy else{throw ControlIssue("请先断开无线连接再更改模式")}
            model.fastWifi=try flag()
        case "dismiss":model.message=nil
        case "displaySettings":openSettings()
        case "screenSettings":screenSettings()
        case "touchSettings":touchSettings()
        case "edge":
            try requireReady()
            guard PanelState.edges.contains(value) else{throw ControlIssue()}
            place(value,save:true)
        case "scale":
            try requireReady()
            guard let number,state.choices.contains(number) else{throw ControlIssue()}
            selectScale(number)
        case "hz":
            try requireReady()
            guard let number,!state.wireless,let usbTablet,let id=link?.transportID,usbTablet.rates.contains(number) else{throw ControlIssue()}
            guard number != state.hz else{return}
            prefs.set(number,forKey:usbTablet.rateKey)
            restartForRate=id
            stopConnection()
        case "brightness":model.brightness=try integer(10...100);model.updateTone()
        case "warmth":model.warmth=try integer(-100...100);model.updateTone()
        case "resetTone":model.resetTone()
        case "compare":
            try requireReady()
            guard let id=screenID(),SizeComparison.shared.show(pad:id,artwork:PadArtwork.device) else{throw ControlIssue("请确认主屏和副屏都已连接")}
        case "practice":try requireReady();showPractice()
        case "resetTouch":
            TouchLayout.reset()
            for key in [PadTextField.preference,PadKeyboardLayout.source,PadKeyboardLayout.preference] {
                prefs.removeObject(forKey:key)
            }
            model.setTouch(TouchOptions())
        case "testGestures":
            try requireReady()
            guard model.options.gesturesEnabled else{throw ControlIssue("请先开启平板手势")}
            DistributedNotificationCenter.default().postNotificationName(TouchOptions.testGestures,object:nil,userInfo:nil,deliverImmediately:true)
        case "trialInspect":model.trial.inspect(model)
        case "trialStart","trialManual":
            try requireReady()
            model.trial.start(model,manual:action=="trialManual")
        case "trialEnable":
            guard model.trial.canEnable else{throw ControlIssue("请先完成触控验证")}
            model.trial.enable()
        case "trialStop":model.trial.stopByUser()
        case "trialRemember":model.trial.remember()
        case "trialForget":model.trial.forget()
        case "trialClosed":model.trial.settingsClosed()
        case "flickSend","flickRecall":
            guard model.flick.manual else{throw ControlIssue("请先横向排列屏幕并允许辅助功能")}
            model.flick.manualMove(action=="flickSend" ? .send:.recall)
        case "flickTest":model.flick.test()
        case "flickEnd":model.flick.endTest()
        case "flickEnabled":model.flick.enable(try flag())
        case "flickScope":
            guard let number,let scope=Scope(rawValue:number) else{throw ControlIssue()}
            model.flick.scope=scope
        case "trackpadSettings":model.flick.trackpadSettings()
        case "soundEnabled":model.sound.set(try flag())
        case "soundRetry":model.sound.retry()
        case "airRetry":airTouch.retry()
        case "wake":
            guard #available(macOS 27,*),AirWakeService.installed != nil else{throw ControlIssue("请先将应用安装到「应用程序」")}
            wakeSettings.setEnabled(try flag())
        case "wakeSettings":SMAppService.openSystemSettingsLoginItems()
        case "touchKeyboard":prefs.set(try flag(),forKey:PadTextField.preference)
        case "keyboardSource":
            guard ["mac","tablet"].contains(value) else{throw ControlIssue()}
            prefs.set(value,forKey:PadKeyboardLayout.source)
        case "keyboardLayout":
            guard PadKeyboardLayout(rawValue:value) != nil else{throw ControlIssue()}
            prefs.set(value,forKey:PadKeyboardLayout.preference)
        case "precision":prefs.set(try flag(),forKey:TouchLayout.menuKey)
        case "feedback":prefs.set(try flag(),forKey:TouchLayout.feedbackKey)
        case "fastScroll":prefs.set(try flag(),forKey:TouchLayout.scrollKey)
        case "pacing":prefs.set(try integer(0...2),forKey:TouchLayout.pacingKey)
        case "leaseEnabled":
            let enabled=try flag()
            guard !enabled || (usbTablet?.gestureEligible==true && state.enhanced && state.ready) else{throw ControlIssue("当前设备或系统未经过小米手势验证")}
            model.gestureLease.enabled=enabled
        default:
            var update=model.options
            switch action {
            case "mode":
                guard let mode=TouchOptions.Mode(rawValue:value) else{throw ControlIssue()}
                update.mode=mode
            case "delay":
                guard let number,let delay=TouchOptions.Delay(rawValue:number) else{throw ControlIssue()}
                update.delay=delay
            case "scrollPercent":
                let speed=try integer(50...175)
                guard speed.isMultiple(of:5) else{throw ControlIssue()}
                update.scrollPercent=speed
            case "momentum":update.momentum=try flag()
            case "holdHint":update.holdHint=try flag()
            case "windowButtons":update.windowButtons=try flag()
            case "restorePointer":update.restorePointer=try flag()
            case "gesturesEnabled":update.gestures.enabled=try flag()
            case "style":
                guard let style=GestureOptions.Style(rawValue:value) else{throw ControlIssue()}
                update.gestures.style=style
            case "up","down","spaces":
                guard let number,let count=GestureOptions.Fingers(rawValue:number) else{throw ControlIssue()}
                if action=="up" {update.gestures.up=count}
                else if action=="down" {update.gestures.down=count}
                else {update.gestures.spaces=count}
            case "macPinch":update.gestures.macPinch=try flag()
            case "macSpread":update.gestures.macSpread=try flag()
            case "macSwitcher":update.gestures.macSwitcher=try flag()
            case "macEditing":update.gestures.macEditing=try flag()
            case "padEditing":update.gestures.padEditing=try flag()
            case "padSwitch":update.gestures.padSwitch=try flag()
            case "padHome":update.gestures.padHome=try flag()
            case "padSwitcher":update.gestures.padSwitcher=try flag()
            default:throw ControlIssue("未知的设置指令")
            }
            model.setTouch(update)
        }
    }
}
