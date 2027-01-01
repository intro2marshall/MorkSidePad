import CoreGraphics
import Foundation

/// One leased pair in the video worker. A system-created mirror alone grants
/// neither a capture target nor touch access. No display IDs come from the Pad.
struct PadMirror {
    let pad,source:CGDirectDisplayID
    let origin:CGPoint
    private(set) var sourceSize:CGSize?
    private static let lock=NSLock()
    private static var active:PadMirror?
    static func select(_ pair:PadMirror?) {
        lock.lock();defer{lock.unlock()}
        active=pair
    }
    static func target(_ pad:CGDirectDisplayID)->CGDirectDisplayID? {
        lock.lock();let pair=active;lock.unlock()
        guard let pair,pair.pad==pad,pair.valid else{return nil}
        return pair.source
    }
    private static func owned(_ id:CGDirectDisplayID)->Bool {
        id != 0 && CGDisplayIsOnline(id) != 0 && CGDisplayIsBuiltin(id)==0 &&
        CGDisplayIsMain(id)==0 && CGDisplayVendorNumber(id)==0x4D45 &&
        CGDisplayModelNumber(id)==0x0606 && CGDisplaySerialNumber(id)==0x06060307
    }
    static func standalone(_ pad:CGDirectDisplayID)->Bool {
        owned(pad) && CGDisplayIsActive(pad) != 0 && CGDisplayIsInMirrorSet(pad)==0
    }
    // A mode helper can outlive the worker that launched it. Recheck the
    // target inside the transaction and never configure the built-in panel,
    // current primary display, mirror, or another display reusing a stale ID.
    static func setTabletMode(_ mode:CGDisplayMode,on id:CGDirectDisplayID)->Bool {
        guard standalone(id) else{return false}
        var config:CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success,let config else{return false}
        guard standalone(id),CGConfigureDisplayWithDisplayMode(config,id,mode,nil) == .success,
              standalone(id) else{
            CGCancelDisplayConfiguration(config)
            return false
        }
        return CGCompleteDisplayConfiguration(config,.forSession) == .success
    }
    init?(_ id:CGDirectDisplayID) {
        let main=CGMainDisplayID()
        guard Self.standalone(id),main != id,CGDisplayIsBuiltin(main) != 0,
              CGDisplayIsActive(main) != 0,CGDisplayIsInMirrorSet(main)==0 else{return nil}
        pad=id;source=main;origin=CGDisplayBounds(id).origin
    }
    private var paired:Bool {
        Self.owned(pad) && CGDisplayMirrorsDisplay(pad)==source
    }
    var valid:Bool {
        paired && CGMainDisplayID()==source && CGDisplayIsBuiltin(source) != 0 &&
        CGDisplayIsActive(source) != 0 && CGDisplayIsInMirrorSet(pad) != 0 &&
        (sourceSize==nil || sourceSize==CGDisplayBounds(source).size)
    }
    private func configure(_ master:CGDirectDisplayID)->Bool {
        var change:CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&change) == .success,let change else{return false}
        guard CGConfigureDisplayMirrorOfDisplay(change,pad,master) == .success else{
            CGCancelDisplayConfiguration(change);return false
        }
        return CGCompleteDisplayConfiguration(change,.forSession) == .success
    }
    private func settled(_ condition:()->Bool)->Bool {
        for _ in 0..<16 {
            if condition(){return true}
            Thread.sleep(forTimeInterval:0.05)
        }
        return condition()
    }
    mutating func enter()->Bool {
        guard Self.standalone(pad),CGMainDisplayID()==source,CGDisplayIsInMirrorSet(source)==0,
              configure(source) else{return false}
        guard settled({valid}) else{return false}
        sourceSize=CGDisplayBounds(source).size
        return valid
    }
    @discardableResult func leave()->Bool {
        // If the user changed the topology independently, never detach a
        // different mirror or change the built-in display's configuration.
        guard paired else{return Self.standalone(pad)}
        guard configure(kCGNullDirectDisplay) else{return false}
        guard settled({Self.standalone(pad)}) else{return false}
        if CGMainDisplayID()==source,CGDisplayBounds(pad).origin != origin {
            var change:CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&change) == .success,let change {
                if Self.standalone(pad) && CGConfigureDisplayOrigin(change,pad,Int32(origin.x),Int32(origin.y)) == .success {
                    CGCompleteDisplayConfiguration(change,.forSession)
                }else{CGCancelDisplayConfiguration(change)}
            }
        }
        return Self.standalone(pad)
    }
}

/// The current encoder is drained before arming. Only a queued keyframe
/// from the same connection may release input on the controller.
final class ModeReceipt {
    private let lock=NSLock()
    private var pending:(UInt64,Data)?
    func arm(_ connection:UInt64,mirrored:Bool,result:UInt8) {
        lock.lock();defer{lock.unlock()}
        pending=(connection,Data([0x8c,0,0,0,2,mirrored ? 1:0,result]))
    }
    func take(_ connection:UInt64)->Data? {
        lock.lock();defer{lock.unlock()}
        guard let (id,data)=pending,id==connection else{return nil}
        pending=nil
        return data
    }
}

/// Use the same even-pixel content rect for NV12 capture and inverse input.
struct MirrorFit {
    let size:CGSize
    let rect:CGRect
    init?(source:CGSize,width:Int,height:Int) {
        guard source.width>2,source.height>2,width>2,height>2 else{return nil}
        size=CGSize(width:width,height:height)
        let scale=min(size.width/source.width,size.height/source.height)
        let w=2*(source.width*scale/2).rounded(),h=2*(source.height*scale/2).rounded()
        guard w>=2,h>=2 else{return nil}
        rect=CGRect(x:2*((size.width-w)/4).rounded(.down),y:2*((size.height-h)/4).rounded(.down),width:w,height:h)
    }
    func map(_ touch:Touch)->Touch? {
        if touch.action==3 || touch.action==4 {return touch}
        let x=(CGFloat(touch.x)/65535*size.width-rect.minX)/rect.width
        let y=(CGFloat(touch.y)/65535*size.height-rect.minY)/rect.height
        guard (0...1).contains(x),(0...1).contains(y) else{return nil}
        return Touch(action:touch.action,pointerId:touch.pointerId,pointerCount:touch.pointerCount,
                     x:Int((x*65535).rounded()),y:Int((y*65535).rounded()))
    }
}
