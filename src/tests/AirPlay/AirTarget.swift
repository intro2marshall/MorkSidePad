import AppKit

func screenID() -> CGDirectDisplayID? {
    var ids=[CGDirectDisplayID](repeating:0,count:32)
    var count:UInt32=0
    guard CGGetActiveDisplayList(UInt32(ids.count),&ids,&count) == .success else { return nil }
    let candidates=ids.prefix(Int(count)).filter { id in
        CGDisplayVendorNumber(id)==1633775724 && CGDisplayModelNumber(id)==1634300528 &&
        id != CGMainDisplayID() && CGDisplayIsInMirrorSet(id)==0
    }
    guard candidates.count==1,let id=candidates.first,
          NSScreen.screens.contains(where:{screen in
              AirDisplay.current()?.id==id &&
              (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id
          }) else{return nil}
    return id
}

struct PadTarget {
    let id:CGDirectDisplayID, uuid:String, bounds:CGRect, pixels:CGSize, refresh:Int
    static func uuidString(_ id:CGDirectDisplayID)->String? {
        guard let ref=CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else{return nil}
        return CFUUIDCreateString(nil,ref) as String
    }
    init?(){
        guard let display=screenID(),let key=Self.uuidString(display),
              let mode=CGDisplayCopyDisplayMode(display),mode.width>mode.height,
              abs(Double(mode.width)/Double(mode.height)-1.6)<0.02,
              CGDisplayRotation(display)==0 else{return nil}
        id=display;uuid=key;bounds=CGDisplayBounds(display)
        pixels=CGSize(width:mode.pixelWidth,height:mode.pixelHeight)
        refresh=Int(mode.refreshRate.rounded())
    }
    var screen:NSScreen?{
        guard screenID()==id,CGDisplayIsActive(id) != 0,CGDisplayIsAsleep(id)==0,
              CGDisplayRotation(id)==0,Self.uuidString(id)==uuid,CGDisplayBounds(id)==bounds,
              let mode=CGDisplayCopyDisplayMode(id),
              Int(mode.refreshRate.rounded())==refresh,CGSize(width:mode.pixelWidth,height:mode.pixelHeight)==pixels else{return nil}
        return NSScreen.screens.first{($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id}
    }
}
