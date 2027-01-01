import Foundation

// The app and its signed display helper may have different defaults domains.
// Read one complete snapshot for each contact, including an already running host.
struct TouchOptions:Codable,Equatable {
    // Mark only pointer events emitted by the tablet's compatibility bridge.
    static let tabletPointerMarker:Int64 = 0x505344544150
    enum Mode:String,Codable,CaseIterable {
        case direct, mouse, off
        var label:String {
            switch self {
            case .direct:return "兼容触控"
            case .mouse:return "鼠标拖动"
            case .off:return "关闭触控"
            }
        }
    }
    enum Delay:Int,Codable,CaseIterable {
        case short=420, standard=560, long=760
        var seconds:Double{ Double(rawValue)/1000 }
        var label:String {
            switch self {case .short:return "短";case .standard:return "标准";case .long:return "长"}
        }
    }
    var mode:Mode = .direct
    var delay:Delay = .standard
    var momentum=true
    var restorePointer=true
    var windowButtons=true
    // Legacy clients still use overview. Optional so 2.12 settings decode unchanged.
    var overview=true
    var tabletGestures:GestureOptions?
    var gestures:GestureOptions {
        get {tabletGestures ?? GestureOptions(enabled:overview)}
        set {tabletGestures=newValue;overview=newValue.enabled && newValue.up == .three && newValue.down == .three}
    }
    var gesturesEnabled:Bool {mode != .off && gestures.enabled && gestures.mask != 0}
    static let testGestures=Notification.Name("local.padside.xiaomi6pro.test-gestures")
    var holdHint=true
    var scrollPercent=100
    var scrollMultiplier:Double { Double(max(50,min(scrollPercent,175)))/100 }
    static let directory=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PadSide")
    static let changed=Notification.Name("local.padside.xiaomi6pro.contact-settings")
    static func load(in dir:URL=directory)->Self {
        let file=dir.appendingPathComponent("touch-options.json")
        if let data=try? Data(contentsOf:file),var prefs=try? JSONDecoder().decode(Self.self,from:data){
            prefs.scrollPercent=min(175,max(50,prefs.scrollPercent))
            return prefs
        }
        var fallback=Self()
        let old=dir.appendingPathComponent("touch-mode.info")
        if let line=try? String(contentsOf:old,encoding:.utf8),line.trimmingCharacters(in:.whitespacesAndNewlines)=="mouse"{
            fallback.mode = .mouse
        }
        return fallback
    }
    func save(in dir:URL=directory)throws{
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let data=try JSONEncoder().encode(self)
        try data.write(to:dir.appendingPathComponent("touch-options.json"),options:.atomic)
        if dir==Self.directory {
            DistributedNotificationCenter.default().postNotificationName(Self.changed,object:nil,userInfo:nil,deliverImmediately:true)
        }
    }
}

// A contact never supplies a keycode, executable, bundle identifier or text.
// 9 carries an observed stroke, 10 an explicit button from the same allowlist.
enum TabletAction:Int,CaseIterable {
    case mission=1, windows, spacePrevious, spaceNext, apps, desktop
    case undo, redo, copy, paste, appPrevious, appNext, switcher
    var bit:Int {1 << (rawValue-1)}
    var editing:Bool {(7...10).contains(rawValue)}
}
struct GestureOptions:Codable,Equatable {
    enum Style:String,Codable,CaseIterable {case mac="Mac", pad="iPad"}
    enum Fingers:Int,Codable,CaseIterable {
        case off=0,three=3,four=4
        var label:String {switch self {case .off:return "关闭";case .three:return "三指";case .four:return "四指"}}
    }
    var enabled=true
    var style:Style = .mac
    var up:Fingers = .three
    var down:Fingers = .three
    var spaces:Fingers = .three
    var macPinch=true
    var macSpread=true
    var macEditing=false
    var macSwitcher=false
    var padEditing=true
    var padSwitch=true
    var padHome=true
    var padSwitcher=true

    func stroke(_ shape:Int,_ count:Int)->TabletAction? {
        guard enabled,count==3 || count==4 else{return nil}
        switch shape {
        case 1:return count==up.rawValue ? .mission:nil
        case 2:return count==down.rawValue ? .windows:nil
        case 3,4:
            if style == .mac {
                guard count==spaces.rawValue else{return nil}
                // Contents follow the fingers, like the macOS Spaces animation.
                return shape==3 ? .spaceNext:.spacePrevious
            }
            if count==3 {return padEditing ? (shape==3 ? .undo:.redo):nil}
            return padSwitch ? (shape==3 ? .appNext:.appPrevious):nil
        case 8:return count==3 && style == .pad && padEditing ? .undo:nil
        case 5,6,7:
            if count==3 {
                guard shape != 7,style == .pad ? padEditing:macEditing else{return nil}
                return shape==5 ? .copy:.paste
            }
            if style == .mac {
                if shape==6 {return macSpread ? .desktop:nil}
                if shape==7 && macSwitcher {return .switcher}
                return macPinch ? .apps:nil
            }
            if shape==6 {return nil}
            if shape==7 && padSwitcher {return .switcher}
            return padHome ? .desktop:nil
        default:return nil
        }
    }
    var mask:Int {
        var result=0
        for fingers in 3...4 {
            for shape in 1...8 {
                if let action=stroke(shape,fingers){result |= action.bit}
            }
        }
        return result
    }
    static func valid(_ kind:Int,_ id:Int,_ count:Int)->Bool {
        (kind==9 && ((count==3 && ((1...6).contains(id) || id==8)) || (count==4 && (1...7).contains(id)))) ||
        (kind==10 && count==1 && TabletAction(rawValue:id) != nil)
    }
    func resolve(_ kind:Int,_ id:Int,_ count:Int)->TabletAction? {
        guard enabled,Self.valid(kind,id,count) else{return nil}
        if kind==9 {return stroke(id,count)}
        guard let action=TabletAction(rawValue:id),mask & action.bit != 0 else{return nil}
        return action
    }
}
extension TouchOptions {
    func gestureNotice(_ result:UInt8=0,_ action:TabletAction?=nil)->Data {
        let mask=gesturesEnabled ? gestures.mask:0
        return Data([0x50,0x53,0x47,0x31,UInt8(mask>>8),UInt8(mask&255),result,UInt8(action?.rawValue ?? 0)])
    }
}
