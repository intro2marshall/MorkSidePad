import Foundation

// The executable is a local pipe fixture. No ADB or Android settings service
// is part of this test binary, and no application defaults are read or written.
let adb=URL(fileURLWithPath:CommandLine.arguments[1])
let scriptURL=URL(fileURLWithPath:CommandLine.arguments[2])
struct USBLink {
    let viewerPort:UInt16
    let transport:Process?
    let reverseName:String
    let transportID:UInt64?
    init(_ port:UInt16=48000,_ route:String="fixture",_ id:UInt64=7){
        viewerPort=port;reverseName=route;transportID=id;transport=nil
    }
}
private enum Wire {
    static var id:UInt64?=7
    static var trusted=true,front=true,reverse=true,cancelled=false,swap=false
    static var responses=[Int]()
    static var attempts=0
    static func reset(_ replies:[Int]=[26,26]){
        id=7;trusted=true;front=true;reverse=true;cancelled=false;swap=false
        responses=replies;attempts=0
    }
}
func usbTransportID()->UInt64? {Wire.id}
func isTablet(transportID:UInt64?)->Bool {precondition(transportID==7);return true}
func hasReverse(_ name:String,_ port:UInt16,transportID:UInt64?)->Bool{
    precondition(transportID==7 && name=="fixture" && port==47000)
    return Wire.reverse
}
enum Receiver:String {
    case touch="local.padside.touch"
    func verified(transportID:UInt64?)->Bool{precondition(transportID==7);return Wire.trusted}
    static func touchIsFront(transportID:UInt64?)->Bool{precondition(transportID==7);return Wire.front}
}
func usb(_ args:[String],timeout:Double,transportID:UInt64?)->(ok:Bool,output:String){
    precondition(transportID==7)
    precondition(args==["shell","am","broadcast","--receiver-registered-only","-a",
                        "local.padside.touch.CHECK_USB","-p",Receiver.touch.rawValue,"--ei","port","48000"])
    precondition(!Wire.responses.isEmpty)
    Wire.attempts+=1
    if Wire.swap {Wire.id=8}
    let code=Wire.responses.removeFirst()
    return (code>=0,"Broadcast completed: result=\(abs(code))")
}

@main enum LeaseChecks {
    static func wait(_ lease:GestureLease,_ predicate:()->Bool) {
        let limit=ProcessInfo.processInfo.systemUptime+3
        while !predicate() && ProcessInfo.processInfo.systemUptime<limit{
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01))
        }
        precondition(predicate(),"fixture timed out, state=\(lease.state), running=\(lease.hasSession)")
    }
    static func lease(_ viewer:UInt16,_ expected:Bool,again:Bool=false) {
        let lease=GestureLease()
        precondition(!lease.hasSession)
        lease.sync(viewer:viewer,transportID:7)
        wait(lease){lease.state == .active || lease.state == .adjusting}
        var answers=[Bool]()
        lease.releaseForWiFi(viewer:viewer+1,transportID:7){answers.append($0)}
        lease.releaseForWiFi(viewer:viewer,transportID:8){answers.append($0)}
        precondition(answers==[false,false] && lease.hasSession)
        answers.removeAll()
        lease.releaseForWiFi(viewer:viewer,transportID:7){answers.append($0)}
        precondition(lease.state == .restoring && answers.isEmpty)
        if again{
            lease.releaseForWiFi(viewer:viewer,transportID:7){answers.append($0)}
            precondition(answers==[false])
        }
        wait(lease){!lease.hasSession}
        precondition(answers==(again ? [false,expected]:[expected]))
        precondition(lease.state == (expected ? .inactive:.recovery))
        precondition(lease.needsRecovery(7) == !expected && !lease.needsRecovery(8))
    }
    static func main(){
        lease(48001,true)
        lease(48002,false)
        lease(48003,false)
        lease(48004,false)
        lease(48005,true,again:true)
        for _ in 1...8 {lease(48006,true)}
        print("PASS 13 live pipe checks, explicit restore before exit, failed/incomplete output, repeated release, swapped viewer")
        precondition(WirelessUSBSource(nil,hostPort:47000,tabletID:7)==nil)
        precondition(WirelessUSBSource(USBLink(),hostPort:47000,tabletID:8)==nil)
        precondition(WirelessUSBSource(USBLink(0),hostPort:47000,tabletID:7)==nil)
        let source=WirelessUSBSource(USBLink(),hostPort:47000,tabletID:7)!
        precondition(source.matches(USBLink(),hostPort:47000,tabletID:7))
        precondition(!source.matches(USBLink(48001),hostPort:47000,tabletID:7))
        precondition(!source.matches(USBLink(48000,"other"),hostPort:47000,tabletID:7))
        precondition(!source.matches(USBLink(48000,"fixture",8),hostPort:47000,tabletID:7))
        precondition(!source.matches(USBLink(),hostPort:47001,tabletID:7))
        precondition(!source.matches(USBLink(),hostPort:47000,tabletID:8))
        func ready(_ timeout:Double=3)->Bool{
            source.rendered(until:ProcessInfo.processInfo.systemUptime+timeout){!Wire.cancelled}
        }
        Wire.reset([0,26,-26,26,26]);precondition(ready() && Wire.attempts==5)
        Wire.reset([30]);precondition(!ready() && Wire.attempts==1)
        Wire.reset();Wire.trusted=false;precondition(!ready() && Wire.attempts==0)
        Wire.reset();Wire.id=8;precondition(!ready() && Wire.attempts==0)
        Wire.reset();Wire.reverse=false;precondition(!ready() && Wire.attempts==0)
        Wire.reset();Wire.swap=true;precondition(!ready() && Wire.attempts==1)
        Wire.reset();Wire.front=false;precondition(!ready() && Wire.attempts==2)
        Wire.reset();Wire.cancelled=true;precondition(!ready() && Wire.attempts==0)
        Wire.reset();precondition(!ready(0) && Wire.attempts==0)
        print("PASS same USB media after Activity recreation, consecutive render replies, cancellation, deadline, pending prompt, wrong cable, trust and focus")
    }
}
