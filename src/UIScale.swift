import AppKit
import CoreGraphics

// Positive legacy values remain selectable. New profiles are persisted separately
// to avoid interpreting an old percentage as a physical-size preference.
enum TabletScale:Int,CaseIterable {
    case match = -1, touch = -2, actual = 100, comfortable = 150, large = 200
    static let manual:[Self]=[.actual,.comfortable,.large]
    static let automatic:[Self]=[.match,.touch]
    static var saved:Self {
        Self(rawValue:UserDefaults.standard.integer(forKey:"desktopProfile")) ?? .match
    }
    func save(){
        let prefs=UserDefaults.standard
        if prefs.integer(forKey:"desktopProfile") != rawValue {prefs.set(rawValue,forKey:"desktopProfile")}
    }
    var launchArgs:[String] {
        switch self {
        case .match:return ["--match-main"]
        case .touch:return ["--touch-reference"]
        case .actual:return ["--native-points"]
        case .comfortable:return ["--scale","1.5"]
        case .large:return ["--scale","2.0"]
        }
    }
    var title:String {
        switch self {
        case .match:return "与主屏同大"
        case .touch:return "触控参考"
        default:return "\(rawValue)%"
        }
    }
    var note:String {
        switch self {
        case .match:return "根据主屏的实际尺寸和分辨率，让两边的文字和图标一样大。"
        case .touch:return "以每点约 0.20 毫米计算适合手指点按的界面大小。"
        default:return "仅调整副屏的界面大小，画面仍以平板原生分辨率传输。"
        }
    }
    var menuTitle:String {
        switch self {
        case .actual:return "100%  ·  2880 × 1800"
        case .comfortable:return "150%  ·  1920 × 1200"
        case .large:return "200%  ·  1440 × 900"
        default:return note
        }
    }
    func desktop(_ reference:PadDesktop?,panel:PadPanel)->PadDesktop? {
        switch self {
        case .match:return reference
        case .touch:return panel.touch
        case .actual:return panel.pixels
        case .comfortable:return panel.scaled(1.5)
        case .large:return panel.scaled(2)
        }
    }
    func matches(_ mode:CGDisplayMode,_ reference:PadDesktop?,panel:PadPanel)->Bool {
        guard let (w,h)=desktop(reference,panel:panel)?.oriented(mode.height>mode.width) else{return false}
        let backing=self == .actual ? 1:2
        return mode.width==w && mode.height==h && mode.pixelWidth==backing*w &&
            mode.pixelHeight==backing*h && (29.5...144.5).contains(mode.refreshRate)
    }
    static func current(_ mode:CGDisplayMode,reference:PadDesktop?,panel:PadPanel)->Self? {
        // At some MacBook settings the physical and 2x presets coincide.
        let preferred=saved
        if preferred.matches(mode,reference,panel:panel){return preferred}
        return allCases.first{$0.matches(mode,reference,panel:panel)}
    }
    static func reference(on display:CGDirectDisplayID,mode:CGDisplayMode,panel:PadPanel)->PadDesktop? {
        guard let ideal=panel.current else{return nil}
        let opts=[kCGDisplayShowDuplicateLowResolutionModes:true] as CFDictionary
        let modes=CGDisplayCopyAllDisplayModes(display,opts) as? [CGDisplayMode] ?? []
        let choices=modes.compactMap { candidate -> PadDesktop? in
            guard (candidate.height>candidate.width)==(mode.height>mode.width),
                  candidate.pixelWidth==2*candidate.width,candidate.pixelHeight==2*candidate.height,
                  abs(candidate.refreshRate-mode.refreshRate)<0.75 else{return nil}
            return PadDesktop(max(candidate.width,candidate.height),min(candidate.width,candidate.height))
        }
        return ideal.nearestRegistered(in:choices) ?? ideal
    }
    static func available(_ display:CGDirectDisplayID,_ mode:CGDisplayMode,reference:PadDesktop?,panel:PadPanel)->[Self] {
        let opts=[kCGDisplayShowDuplicateLowResolutionModes:true] as CFDictionary
        let list=CGDisplayCopyAllDisplayModes(display,opts) as? [CGDisplayMode] ?? []
        return allCases.filter { preset in
            list.contains { ($0.height>$0.width)==(mode.height>mode.width) && preset.matches($0,reference,panel:panel) && abs($0.refreshRate-mode.refreshRate)<0.75 }
        }
    }
}

extension Coordinator {
    func followReference(_ id:CGDirectDisplayID,_ mode:CGDisplayMode) {
        guard let panel=activePanel else{return}
        let reference=TabletScale.reference(on:id,mode:mode,panel:panel)
        let previous=lastReference
        lastReference=reference
        let preferred=TabletScale.saved
        // Reconcile once after the display settles. Repeated checks must
        // respect a later manual choice in System Settings.
        let first=reconcileInitialSize
        if reference != nil {reconcileInitialSize=false}
        let moved=previous.map{$0 != reference && TabletScale.match.matches(mode,$0,panel:panel)} ?? false
        if preferred == .match,let reference,(first || moved),!preferred.matches(mode,reference,panel:panel) {
            guard TabletScale.available(id,mode,reference:reference,panel:panel).contains(.match) else{
                model.message="主屏尺寸已变化，请重新连接副屏来匹配新的大小。"
                return
            }
            selectScale(preferred.rawValue)
            return
        }
        if let selected=TabletScale.current(mode,reference:reference,panel:panel) {selected.save()}
    }
    func selectScale(_ value:Int) {
        guard !shuttingDown,!changingScale,phase == .ready,let id=screenID(),let mode=CGDisplayCopyDisplayMode(id),
              let selected=TabletScale(rawValue:value) else {return}
        guard let panel=activePanel else{return}
        let reference=TabletScale.reference(on:id,mode:mode,panel:panel)
        guard let (w,h)=selected.desktop(reference,panel:panel)?.oriented(mode.height>mode.width),
              TabletScale.available(id,mode,reference:reference,panel:panel).contains(selected) else{return}
        reconcileInitialSize=false
        if selected.matches(mode,reference,panel:panel) {selected.save();lastReference=reference;publish();return}
        let side=originText(id)
        let args=["set-mode",String(id),String(w),String(h),selected == .actual ? "0":"1",String(Int(mode.refreshRate.rounded()))]
        SizeComparison.shared.hide()
        model.trial.end("界面大小已更改。将核对当前显示模式的直触记录。")
        changingScale=true
        model.message=nil
        publish()
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            // Apply in the short-lived mode helper, keeping the running capture session.
            let result=screenID()==id && command(host,args,timeout:5).ok
            DispatchQueue.main.asyncAfter(deadline:.now()+0.42) {
                guard let self else {return}
                self.changingScale=false
                guard !self.shuttingDown, screenID()==id else {self.publish();return}
                guard result, let fresh=CGDisplayCopyDisplayMode(id),selected.matches(fresh,reference,panel:panel) else {
                    self.model.message="未能切换界面大小，请检查副屏连接。"
                    self.publish()
                    return
                }
                selected.save()
                if !self.model.wireless.usingLAN {self.model.trial.scheduleRestore()}
                self.lastReference=reference
                if originText(id) != side {self.place(side,save:false)}
                self.check()
            }
        }
    }
}
