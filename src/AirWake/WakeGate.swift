import Foundation
import CoreGraphics

// One launch per connected display, including when padside was already open.
// Sleep, an invalid mode and a user's quit leave the current claim intact.
struct WakeGate {
    struct Target:Equatable {
        let id:UInt32
        let uuid:String
    }
    enum Screen {
        case absent, changing, ready(Target)
    }
    enum Decision:Equatable {
        case idle, recheck, launch(Target)
    }
    static let delays:[TimeInterval]=[0.12,0.3,0.6,1.2,2.0]
    static func unlocked(_ session:[String:Any]?,uid:UInt32)->Bool {
        guard let session else{return false}
        return session[kCGSessionOnConsoleKey as String] as? Bool == true &&
            session[kCGSessionLoginDoneKey as String] as? Bool == true &&
            (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value==uid &&
            session["CGSSessionScreenIsLocked"] as? Bool != true
    }
    private var handled:Target?
    private var missingSince:TimeInterval?

    // CoreGraphics can explicitly report a removal and the next addition
    // in the same notification burst, even when the UUID will be reused.
    mutating func removed(_ display:UInt32) {
        if handled?.id==display {handled=nil;missingSince=nil}
    }
    mutating func suspended(){
        missingSince=nil
    }
    mutating func evaluate(_ screen:Screen,sessionReady:Bool,otherDisplay:Bool,
                           running:Bool,now:TimeInterval)->Decision {
        guard sessionReady else{suspended();return .recheck}
        switch screen {
        case .absent:
            // Do not treat a temporarily missing AppKit screen as a disconnect.
            if missingSince==nil {missingSince=now}
            if let missingSince,now-missingSince>=0.9 {handled=nil}
            return .recheck
        case .changing:
            missingSince=nil
            return .recheck
        case .ready(let target):
            missingSince=nil
            if running || handled==target {
                handled=target
                return .idle
            }
            guard !otherDisplay else{return .recheck}
            handled=target
            return .launch(target)
        }
    }
    mutating func failed(_ target:Target) {
        if handled==target {handled=nil}
    }
}
