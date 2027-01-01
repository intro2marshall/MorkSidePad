import AppKit
import Foundation

// A fresh directory and invented identities only. The real user profile,
// hardware and application support folder are never consulted by the tests.
struct ResultText {let ok:Bool, output:String}
func isTablet()->Bool{fatalError("No USB in recall test")}
func usb(_ args:[String],timeout:Double)->ResultText{fatalError("No USB in recall test")}
func command(_ exe:URL,_ args:[String],timeout:Double)->ResultText{fatalError("No Bluetooth lookup in recall test")}

@main enum RecallChecks {
    static func main() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let url=root.appendingPathComponent("Recall.json")
        defer{try? FileManager.default.removeItem(at:root)}
        func tag(_ x:String)->String{String(repeating:x,count:64)}
        func record(_ w:Int=1393,_ h:Int=871,_ hz:Int=144,_ change:String="")->RememberedPad {
            RememberedPad(mac:tag(change=="mac" ? "f":"a"),tablet:tag(change=="tablet" ? "f":"b"),
                wire:tag(change=="usb" ? "f":"c"),hardware:tag(change=="hid" ? "f":"d"),
                display:change=="display" ? UUID().uuidString:"00000000-1122-3344-5566-778899AABBCC",
                width:w,height:h,backingWidth:w*2,backingHeight:h*2,hz:hz)
        }
        let v2=record(),size=record(1197,749)
        try v2.store(url)
        let raw=try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as! [String:Any]
        precondition(raw["additionalModes"]==nil && RememberedPad.read(url)==v2)
        precondition(!v2.allows(size) && v2.allows(v2))
        let current=v2.addingVerifiedMode(size)!
        precondition(current.allows(v2) && current.allows(size))
        precondition(current.addingVerifiedMode(size)==current)
        try current.store(url)
        precondition(RememberedPad.read(url)==current)
        for field in ["mac","tablet","usb","hid","display"] {
            let other=record(1197,749,144,field)
            precondition(!current.allows(other) && current.addingVerifiedMode(other)==nil)
        }
        for bad in [record(1197,749,29),record(749,1197),record(1600,280),record(1393,871,145)] {
            precondition(!bad.valid && current.addingVerifiedMode(bad)==nil)
        }
        precondition(!current.allows(record(1197,749,120)))
        var growing=current
        for rate in 90...120{growing=growing.addingVerifiedMode(record(1197,749,rate))!}
        try growing.store(url)
        precondition(growing.additionalModes?.count==12 && RememberedPad.read(url)==growing)
        precondition(growing.allows(v2) && !growing.allows(size))
        try FileManager.default.setAttributes([.posixPermissions:0o644],ofItemAtPath:url.path)
        precondition(RememberedPad.read(url)==nil)
        print("PASS v2 trust migration, explicit display modes, all five peer fields, invalid modes, bounds and file permissions")
    }
}
