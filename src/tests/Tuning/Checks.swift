import AppKit
import CryptoKit

@main enum Checks {
    static func main()throws{
        let base=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let size=CGSize(width:2786,height:1742)
        let display=CGSize(width:1393,height:871)
        let packed=TouchLayout.pack(pixels:size,desktop:display,bar:30,precision:true,feedback:true,pacing:0)
        precondition(packed==[10,226,6,206,62,4])
        precondition(TouchLayout.pack(pixels:size,desktop:display,bar:0,precision:true,feedback:false,pacing:2)==[10,226,6,206,0,2])
        precondition(TouchLayout.pack(pixels:.zero,desktop:display,bar:30,precision:true,feedback:true,pacing:1).isEmpty)
        precondition(TouchLayout.pack(pixels:size,desktop:display,bar:30,precision:false,feedback:false,pacing:1)==[10,226,6,206,0,1])
        print("PASS physical layout, hidden menu, options and rejected geometry")
        let arguments=CommandLine.arguments
        let pin=arguments.count==3 ? try String(contentsOfFile:arguments[1],encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines):String(repeating:"0",count:40)
        let hid=try Data(contentsOf:base.appendingPathComponent("src/tablet/res/raw/padside_touch.bin"))
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("PadSide-"+UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:tmp)}
        let bundle=tmp.appendingPathComponent("test.bundle"),info=bundle.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(at:info.deletingLastPathComponent(),withIntermediateDirectories:true)
        let placeholder=String(repeating:"3",count:64)
        var meta:[String:Any]=["CFBundleIdentifier":ReceiverReceipt.identifier,"CFBundlePackageType":"BNDL","CFBundleVersion":"5","PadSidePackage":"local.padside.touch","PadSideProtocol":23,"PadSideDigest":placeholder,"PadSideHID":SHA256.hash(data:hid).map{String(format:"%02x",$0)}.joined()]
        func save()throws{try PropertyListSerialization.data(fromPropertyList:meta,format:.xml,options:0).write(to:info,options:.atomic)}
        try save()
        func valid(_ key:String,_ hash:String,_ report:Data)->Bool{
            ReceiverReceipt.validate(bundle,digest:hash,pin:key,hid:report)
        }
        precondition(!valid(pin,placeholder,hid))
        guard arguments.count==3 else{
            print("PASS unsigned receipt rejected. Signed receipt test needs an existing public fixture")
            return
        }
        let signed=URL(fileURLWithPath:arguments[2],isDirectory:true)
        try FileManager.default.removeItem(at:bundle)
        try FileManager.default.copyItem(at:signed,to:bundle)
        meta=try PropertyListSerialization.propertyList(from:Data(contentsOf:info),options:[],format:nil) as! [String:Any]
        let digest=meta["PadSideDigest"] as! String
        guard valid(pin,digest,hid) else{print("FAIL valid signed receipt");exit(1)}
        precondition(!valid(String(repeating:"A",count:40),digest,hid))
        precondition(!valid(pin,digest+"3",hid))
        precondition(!valid(pin,String(repeating:"0",count:64),hid))
        precondition(!valid(pin,digest,Data(repeating:0,count:247)))
        meta["CFBundleVersion"]="0";try save()
        precondition(!valid(pin,digest,hid))
        print("PASS pinned signed receipt. Unsigned, altered, wrong identity, digest or HID rejected")
    }
}
