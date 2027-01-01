import Foundation
import CoreGraphics

/// One output per desktop. Movement without a focus change does not count.
/// If a window straddles displays, the Pad needs a strict majority.
enum AudioFocus {
    static func onPad(_ layout:Layout,window:CGRect?,desktop:UInt32?=nil)->Bool{
        guard let r=window else{return desktop==layout.pad.id}
        guard r.minX.isFinite,r.minY.isFinite,r.width.isFinite,r.height.isFinite,
              r.width>0,r.height>0,layout.owner(of:r)==layout.pad.id else{return false}
        let part=layout.pad.bounds.intersection(r)
        return !part.isEmpty && part.width*part.height>r.width*r.height*0.5
    }
}

// A paused player can keep its sound device open. Waiting for nonzero PCM
// must never spend the retry budget for a real device transition.
struct AudioRecovery {
    enum Event {case silence, audioChange, receiver}
    private(set) var failures=0
    mutating func reset(){failures=0}
    mutating func delay(after event:Event)->TimeInterval {
        let delays:[TimeInterval]
        switch event {
        case .silence:
            reset()
            return 0.06
        case .audioChange:delays=[0.035,0.090,0.25,0.6,1.5,3.0]
        case .receiver:delays=[0.6,1.6,4,10]
        }
        let next=delays[min(failures,delays.count-1)]
        failures=min(6,failures+1)
        return next
    }
}
