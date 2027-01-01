import Foundation
import AppKit
import IOKit

// Read-only hardware verification. Does not change a binding, read a
// contact, request access, or start an Android activity.
let assertActive=CommandLine.arguments.contains("--direct")
var linkedEvents=Set<UInt64>()
var padHasTouch=false
let expected=try Data(contentsOf:URL(fileURLWithPath:"/Applications/MorkSidePad.app/Contents/Resources/PadTouch.hid"))
func value(_ s:io_service_t,_ property:String)->Any?{
 IORegistryEntryCreateCFProperty(s,property as CFString,nil,0)?.takeRetainedValue()
}
func ancestor(_ s:io_service_t,_ property:String)->Any?{
 IORegistryEntrySearchCFProperty(s,kIOServicePlane,property as CFString,nil,IOOptionBits(kIORegistryIterateRecursively|kIORegistryIterateParents))
}
func uuid()->String?{
 guard let screen=NSScreen.screens.first(where:{scr in
   guard let n=(scr.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else{return false}
   return n != CGMainDisplayID() && CGDisplayIsInMirrorSet(n)==0 && CGDisplayIsActive(n) != 0 && CGDisplayRotation(n)==0 && CGDisplayVendorNumber(n)==0x4d45 && CGDisplayModelNumber(n)==0x606 && CGDisplaySerialNumber(n)==0x6060307
 }),let id=(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
 let ref=CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else{return nil}
 if #available(macOS 27.0,*){padHasTouch=screen.touchCapabilities.contains(.multiTouch)}
 return CFUUIDCreateString(nil,ref) as String
}
func state()->String{
 let target=uuid()
 var output=[String]()
 for kind in ["IOHIDDevice","IOHIDInterface","AppleUserHIDEventService","IOHIDEventService"] {
    var iter:io_iterator_t=0
    guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching(kind),&iter)==KERN_SUCCESS else{continue}
    defer{IOObjectRelease(iter)}
    while true {
        let service=IOIteratorNext(iter)
        if service==0{break}
        defer{IOObjectRelease(service)}
        guard value(service,"PrimaryUsagePage") as? Int==13 && value(service,"PrimaryUsage") as? Int==4 else{continue}
        let descriptor=ancestor(service,"ReportDescriptor") as? Data
        let transport=ancestor(service,"Transport") as? String
        guard descriptor==expected || transport=="Bluetooth" else{continue}
        let props=value(service,"HIDEventServiceProperties") as? [String:Any]
        let assigned = (props?["displayUUID"] as? String) ?? (ancestor(service,"displayUUID") as? String)
        let matches = target != nil && assigned?.lowercased()==target?.lowercased()
        if matches && descriptor==expected && transport=="Bluetooth" && kind.hasSuffix("HIDEventService") {
            var identifier:UInt64=0
            if IORegistryEntryGetRegistryEntryID(service,&identifier)==KERN_SUCCESS,identifier != 0 {
                linkedEvents.insert(identifier)
            }
        }
        let dispatch=(ancestor(service,"DigitizerCollectionDispatch") as? NSNumber)?.boolValue ?? false
        let integrated=(ancestor(service,"DisplayIntegrated") as? NSNumber)?.boolValue ?? false
        output.append("\(kind) bluetooth=\(transport=="Bluetooth") descriptor=\(descriptor==expected) bytes=\(descriptor?.count ?? -1) registered=\(assigned != nil) matches=\(matches) integrated=\(integrated) collection=\(dispatch)")
    }
 }
 if output.isEmpty{output.append("No Pad Bluetooth digitizer registered")}
 return "display=\(target != nil) "+output.joined(separator:"\n")
}
print(state())
if assertActive {
    guard padHasTouch,linkedEvents.count==1 else{
        print("No single active matching digitizer and multitouch extension")
        exit(1)
    }
    print("PASS exactly one new Bluetooth touch service matches the tablet descriptor and its multitouch display")
}
