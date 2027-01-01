import Foundation
import IOKit
import CryptoKit

// Match ONLY a newly arriving Bluetooth digitizer carrying the exact
// descriptor shipped with this app. Never bind by vendor, display name,
// product name or "the first touchscreen". Other services remain untouched.
struct DigitizerIdentity {
    let page:Int?, usage:Int?, transport:String?, descriptor:Data?
    func matches(_ expected:Data)->Bool {
        page==13 && usage==4 && transport=="Bluetooth" && !expected.isEmpty && descriptor==expected
    }
}
enum TouchBinding:Equatable {
    case pending, unmatched, linked, rejected, gone, ambiguous
}

private func padServiceArrived(_ pointer:UnsafeMutableRawPointer?,_ iterator:io_iterator_t) {
    guard let pointer else{return}
    Unmanaged<TouchAttachment>.fromOpaque(pointer).takeUnretainedValue().consume(iterator,initial:false)
}

final class TouchAttachment {
    private let lane=DispatchQueue(label:"local.padside.digitizer",qos:.userInteractive)
    private let descriptor:Data, target:String
    private let expectedPeer:String?
    private var notifications:IONotificationPortRef?
    private var tokens=[io_iterator_t]()
    private var deviceToken:io_iterator_t=0
    private var physical:UInt64?
    private var matched:UInt64?
    private var status=TouchBinding.pending
    private var enabled=false

    init(descriptor:Data,target:String,expectedPeer:String?=nil){
        self.descriptor=descriptor;self.target=target;self.expectedPeer=expectedPeer
    }
    // HyperOS exposes the full address as its HID serial. Require this
    // independent, complete match for a remembered pair.
    static func peerMatches(_ raw:String?,_ expected:String)->Bool{
        guard let raw else{return false}
        let address=raw.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
            .replacingOccurrences(of:":",with:"").replacingOccurrences(of:"-",with:"")
        guard address.utf8.count==12,address.allSatisfy(\.isHexDigit) else{return false}
        return SHA256.hash(data:Data(("PadSide/pad/v1:"+address).utf8))
            .map{String(format:"%02x",$0)}.joined()==expected
    }
    private func checkPeer(_ service:io_service_t,_ expected:String)->Bool{
        Self.peerMatches(inherited(service,"SerialNumber") as? String,expected)
    }
    func matchesPeer(_ expected:String)->Bool{
        lane.sync {
            guard status == .linked,let id=matched else{return false}
            let s=IOServiceGetMatchingService(kIOMainPortDefault,IORegistryEntryIDMatching(id))
            guard s != 0 else{return false}
            defer{IOObjectRelease(s)}
            return binding(s)?.caseInsensitiveCompare(target) == .orderedSame &&
                inherited(s,"Transport") as? String=="Bluetooth" &&
                inherited(s,"ReportDescriptor") as? Data==descriptor && checkPeer(s,expected)
        }
    }

    // Inspect an existing AirPlay association without registering a listener
    // or writing any properties. The same event can appear in both classes.
    func existing()->TouchBinding {
        var ids=Set<UInt64>()
        var result=TouchBinding.gone
        for kind in ["AppleUserHIDEventService","IOHIDEventService"] {
            var iterator:io_iterator_t=0
            guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching(kind),&iterator)==KERN_SUCCESS
            else{return .rejected}
            defer{IOObjectRelease(iterator)}
            while true {
                let service=IOIteratorNext(iterator)
                guard service != 0 else{break}
                defer{IOObjectRelease(service)}
                guard value(service,"PrimaryUsagePage") as? Int==13,value(service,"PrimaryUsage") as? Int==4,
                      inherited(service,"Transport") as? String=="Bluetooth",
                      inherited(service,"ReportDescriptor") as? Data==descriptor else{continue}
                var id:UInt64=0
                guard IORegistryEntryGetRegistryEntryID(service,&id)==KERN_SUCCESS,id != 0 else{return .rejected}
                ids.insert(id)
                guard ids.count==1 else{return .ambiguous}
                if let expectedPeer,!checkPeer(service,expectedPeer){return .rejected}
                guard let assigned=localBinding(service) else{return .pending}
                guard assigned.caseInsensitiveCompare(target) == .orderedSame else{return .rejected}
                result = .linked
            }
        }
        return result
    }

    func arm()->Bool {
        lane.sync {
            guard !enabled,UUID(uuidString:target) != nil,!descriptor.isEmpty,
                  let port=IONotificationPortCreate(kIOMainPortDefault) else{return false}
            notifications=port
            IONotificationPortSetDispatchQueue(port,lane)
            // The same Bluetooth device may first appear as an IOHIDDevice
            // and later publish one event service. Associate the display as
            // soon as its complete identity is present. A parent alone is
            // never proof of direct input or even of a matched event service.
            for kind in ["IOHIDDevice","AppleUserHIDEventService","IOHIDEventService"] {
                var token:io_iterator_t=0
                let result=IOServiceAddMatchingNotification(port,kIOFirstMatchNotification,IOServiceMatching(kind),
                          padServiceArrived,Unmanaged.passUnretained(self).toOpaque(),&token)
                if result==KERN_SUCCESS{
                    if kind=="IOHIDDevice"{deviceToken=token}
                    tokens.append(token)
                    consume(token,initial:true)
                }
            }
            enabled = tokens.contains{$0 != deviceToken}
            return enabled
        }
    }
    func stop(){
        lane.sync {
            enabled=false
            if let port=notifications {
                IONotificationPortSetDispatchQueue(port,nil)
                IONotificationPortDestroy(port)
            }
            notifications=nil
            for token in tokens{IOObjectRelease(token)}
            tokens.removeAll()
            deviceToken=0;physical=nil;matched=nil;status = .pending
        }
        // Drain any work already submitted by IOKit before releasing context.
        lane.sync {}
    }
    private func value(_ s:io_service_t,_ key:String)->Any? {
        IORegistryEntryCreateCFProperty(s,key as CFString,nil,0)?.takeRetainedValue()
    }
    private func inherited(_ s:io_service_t,_ key:String)->Any? {
        let flags=IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        return IORegistryEntrySearchCFProperty(s,kIOServicePlane,key as CFString,nil,flags)
    }
    private func localBinding(_ s:io_service_t)->String?{
        let info=value(s,"HIDEventServiceProperties") as? [String:Any]
        return (info?["displayUUID"] as? String) ?? (value(s,"displayUUID") as? String)
    }
    private func binding(_ s:io_service_t)->String?{
        localBinding(s) ?? (inherited(s,"displayUUID") as? String)
    }
    fileprivate func consume(_ iterator:io_iterator_t,initial:Bool){
        while true {
            let service=IOIteratorNext(iterator)
            guard service != 0 else{break}
            defer{IOObjectRelease(service)}
            guard !initial, enabled, status != .ambiguous, status != .rejected,
                  value(service,"PrimaryUsagePage") as? Int == 13,
                  value(service,"PrimaryUsage") as? Int == 4 else{continue}
            let candidate=DigitizerIdentity(page:13,usage:4,transport:inherited(service,"Transport") as? String,
                                            descriptor:inherited(service,"ReportDescriptor") as? Data)
            guard candidate.matches(descriptor) else{
                if matched==nil && candidate.transport=="Bluetooth"{status = .unmatched}
                continue
            }
            if let expectedPeer,!checkPeer(service,expectedPeer){status = .rejected;continue}
            var id:UInt64=0
            guard IORegistryEntryGetRegistryEntryID(service,&id)==KERN_SUCCESS,id != 0 else{continue}
            if iterator==deviceToken {
                if let physical,physical != id {status = .ambiguous;continue}
                physical=id
                if let prior=binding(service) {
                    if prior.caseInsensitiveCompare(target) != .orderedSame {status = .rejected}
                }else{
                    // Some transports only accept the property on the event
                    // service. The downstream readback and user test are mandatory.
                    _=IORegistryEntrySetCFProperty(service,"displayUUID" as CFString,target as CFString)
                }
                continue
            }
            if let matched {
                if matched != id{status = .ambiguous}
                continue
            }
            matched=id
            // The attachment-time displayUUID property is undocumented on
            // macOS 27. It belongs to this one transient service. An existing
            // binding to another screen is a hard stop. No USB resets.
            let prior=binding(service)
            if let prior,prior.caseInsensitiveCompare(target) != .orderedSame {
                status = .rejected
                continue
            }
            if localBinding(service) != nil {status = .linked;continue}
            // Also place it on the event service itself. An inherited value
            // may not have propagated to its HIDEventServiceProperties yet.
            let result=IORegistryEntrySetCFProperty(service,"displayUUID" as CFString,target as CFString)
            status = result==KERN_SUCCESS || prior != nil ? .linked:.rejected
        }
    }
    func read()->TouchBinding {
        lane.sync {
            guard status == .linked,let id=matched else{return status}
            let service=IOServiceGetMatchingService(kIOMainPortDefault,IORegistryEntryIDMatching(id))
            guard service != 0 else{return .gone}
            defer{IOObjectRelease(service)}
            guard let assigned=binding(service) else{return .pending}
            return assigned.caseInsensitiveCompare(target) == .orderedSame ? .linked:.rejected
        }
    }
}
