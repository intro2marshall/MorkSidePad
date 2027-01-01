import CoreGraphics
let pointer:[CGEventType]=[.mouseMoved,.leftMouseDown,.rightMouseDown,.scrollWheel,.leftMouseDragged,.rightMouseDragged]
guard pointer.allSatisfy({CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:$0)>3}) else{exit(2)}
var list = [CGDirectDisplayID](repeating:0,count:16)
var n:UInt32=0
guard CGGetActiveDisplayList(16,&list,&n) == .success else{exit(1)}
let pads=list.prefix(Int(n)).filter{ id in id != CGMainDisplayID() && CGDisplayVendorNumber(id)==0x4D45 && CGDisplayModelNumber(id)==0x0606 && CGDisplaySerialNumber(id)==0x06060307 && CGDisplayIsAsleep(id)==0 && CGDisplayIsInMirrorSet(id)==0}
guard pads.count==1 else{exit(1)}
print(pads[0])