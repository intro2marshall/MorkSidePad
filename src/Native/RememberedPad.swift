import AppKit
import CryptoKit

// Consent to resume is scoped to one Mac, its paired tablet, this layout
// and this exact HID descriptor. Never persist the addresses or USB serial.
struct RememberedPad:Codable,Equatable {
    let mac,tablet,wire,hardware:String
    let display:String
    let width,height,backingWidth,backingHeight,hz:Int
    // The primary fields keep a v2 record readable on rollback. Extra modes
    // are accepted only for the same device, wire, display and descriptor.
    struct Mode:Codable,Hashable {
        let width,height,backingWidth,backingHeight,hz:Int
        var valid:Bool {
            (640...4096).contains(width) && (360...4096).contains(height) &&
            width>height && width<=3*height &&
            ((backingWidth==width && backingHeight==height) ||
                (backingWidth==2*width && backingHeight==2*height)) && (30...144).contains(hz)
        }
    }
    private(set) var additionalModes:[Mode]?=nil
    private var mode:Mode {
        Mode(width:width,height:height,backingWidth:backingWidth,backingHeight:backingHeight,hz:hz)
    }
    private func sameEndpoint(_ other:Self)->Bool{
        mac==other.mac && tablet==other.tablet && wire==other.wire &&
        hardware==other.hardware && display==other.display
    }
    private func contains(_ candidate:Mode)->Bool {
        candidate==mode || additionalModes?.contains(candidate)==true
    }
    func allows(_ measured:Self)->Bool {
        valid && measured.valid && sameEndpoint(measured) && contains(measured.mode)
    }
    func addingVerifiedMode(_ measured:Self)->Self?{
        guard valid,measured.valid,sameEndpoint(measured),measured.additionalModes==nil else{return nil}
        if contains(measured.mode){return self}
        var updated=self
        var entries=additionalModes ?? []
        entries.append(measured.mode)
        updated.additionalModes=Array(entries.suffix(12))
        return updated.valid ? updated:nil
    }
    static var location:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("PadSide/RememberedPad.json")
    }
    static func hash(_ s:String)->String{hex(SHA256.hash(data:Data(s.utf8)))}
    static func hex<S:Sequence>(_ d:S)->String where S.Element==UInt8{
        d.map{String(format:"%02x",$0)}.joined()
    }
    static func address(_ raw:String?,role:String)->String? {
        guard let raw else{return nil}
        let clean=raw.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
            .replacingOccurrences(of:":",with:"").replacingOccurrences(of:"-",with:"")
        guard clean.count==12,clean.utf8.count==12,clean.allSatisfy(\.isHexDigit),
              !["020000000000","000000000000","FFFFFFFFFFFF"].contains(clean) else{return nil}
        return hash("PadSide/"+role+"/v1:"+clean)
    }
    static func currentMac()->String? {
        let r=command(URL(fileURLWithPath:"/usr/sbin/system_profiler"),["SPBluetoothDataType","-json"],timeout:6)
        guard r.ok,let data=try? JSONSerialization.jsonObject(with:Data(r.output.utf8)) as? [String:Any],
              let info=(data["SPBluetoothDataType"] as? [[String:Any]])?.first,
              let controller=info["controller_properties"] as? [String:Any],
              controller["controller_state"] as? String == "attrib_on" else{return nil}
        return address(controller["controller_address"] as? String,role:"mac")
    }
    static func currentTablet()->String? {
        // HyperOS masks the OUI in dumpsys bluetooth_manager. Compare the
        // complete hardware address with macOS's HID serial. Never use the
        // redacted prefix or a suffix as a substitute for the device.
        let bt=usb(["shell","settings","get","secure","bluetooth_address"],timeout:4)
        guard bt.ok,!bt.output.hasPrefix("00:00:00:") else{return nil}
        return address(bt.output,role:"pad")
    }
    static func currentWire()->String? {
        let id=usb(["get-serialno"],timeout:3)
        guard id.ok,(6...128).contains(id.output.utf8.count),id.output.lowercased() != "unknown" else{return nil}
        return hash("PadSide/usb/v1:"+id.output)
    }
    static func capture(_ target:PadTarget,hid:Data)->Self?{
        guard isTablet(),hid.count==247,let mac=currentMac(),let tablet=currentTablet(),let wire=currentWire(),
              let mode=CGDisplayCopyDisplayMode(target.id),CGDisplayRotation(target.id)==0 else{return nil}
        return Self(mac:mac,tablet:tablet,wire:wire,hardware:hex(SHA256.hash(data:hid)),display:target.uuid,
                    width:Int(target.bounds.width),height:Int(target.bounds.height),
                    backingWidth:Int(target.pixels.width),backingHeight:Int(target.pixels.height),
                    hz:Int(mode.refreshRate.rounded()))
    }
    func screenMatches(_ target:PadTarget,hid:Data)->Bool{
        guard valid,let actual=CGDisplayCopyDisplayMode(target.id),CGDisplayRotation(target.id)==0,
              display==target.uuid,hardware==Self.hex(SHA256.hash(data:hid)) else{return false}
        return contains(Mode(width:Int(target.bounds.width),height:Int(target.bounds.height),
            backingWidth:Int(target.pixels.width),backingHeight:Int(target.pixels.height),hz:Int(actual.refreshRate.rounded())))
    }
    var hostDigest:[UInt8]{ Self.hostDigest(mac) }
    static func hostDigest(_ mac:String)->[UInt8] {
        let bytes=Array(mac.utf8)
        guard bytes.count==64 else{return []}
        return stride(from:0,to:64,by:2).compactMap{UInt8(String(decoding:bytes[$0...($0+1)],as:UTF8.self),radix:16)}
    }
    var valid:Bool{
        let extras=additionalModes ?? []
        return [mac,tablet,wire,hardware].allSatisfy{ReceiverReceipt.fixedHex($0,count:64)} &&
         mac != tablet && UUID(uuidString:display) != nil && mode.valid &&
         extras.count<=12 && extras.allSatisfy{$0.valid && $0 != mode} && Set(extras).count==extras.count
    }
    static func read(_ url:URL=location)->Self?{
        guard let a=try? FileManager.default.attributesOfItem(atPath:url.path),
              a[.type] as? FileAttributeType == .typeRegular,
              (a[.ownerAccountID] as? NSNumber)?.uint32Value==getuid(),
              ((a[.posixPermissions] as? NSNumber)?.intValue ?? 0o777)&0o077==0,
              (a[.size] as? NSNumber)?.intValue ?? 4097 <= 4096,
              let d=try? Data(contentsOf:url),let result=try? JSONDecoder().decode(Self.self,from:d),result.valid else{return nil}
        return result
    }
    func store(_ url:URL=location)throws{
        guard valid else{throw CocoaError(.fileWriteInvalidFileName)}
        let fm=FileManager.default,folder=url.deletingLastPathComponent()
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let tmp=folder.appendingPathComponent(".PadSide-"+UUID().uuidString)
        defer{try? fm.removeItem(at:tmp)}
        let d=try JSONEncoder().encode(self)
        guard fm.createFile(atPath:tmp.path,contents:d,attributes:[.posixPermissions:0o600]),
            Self.read(tmp)==self,rename(tmp.path,url.path)==0 else{throw CocoaError(.fileWriteUnknown)}
    }
}
