// Offline doubles for system and transport events. The real AirPlayTouch
// coordination logic runs on the main run loop without touching a device.
import AppKit

// Advance listener cooldowns without delaying the production poll loop.
enum ProcessInfo {
    static var offset:TimeInterval=0
    static var processInfo:Clock{Clock()}
    struct Clock {var systemUptime:TimeInterval{Foundation.ProcessInfo.processInfo.systemUptime+offset}}
}
enum NativeTrial {static var consoleReady=true}
enum Phase {case offline,ready}
class Panel {
    var air:AirPlayStatus?,message:String?
    struct Trial{var running=false}
    struct Wireless{var busy=false}
    var trial=Trial(),wireless=Wireless()
}
class Coordinator{
    var active=false,shuttingDown=false,cleaning=false,attaching=false
    var model=Panel(),phase=Phase.offline,item:NSStatusItem?
}
struct AirDisplay:Equatable {
    static var count=1,index=1
    var index:Int
    var uuid:String{"display-\(index)"}
    var summary:String{"AirPlay"}
    var proofArguments:[String]{[uuid]}
    static func screens()->[Int]{Array(repeating:index,count:count)}
    static func current(_ list:[Int]=screens())->AirDisplay?{list.count==1 ? Self(index:list[0]):nil}
}
let appDir=URL(fileURLWithPath:"/nonexistent")
func screenID()->Int?{nil}
struct Probe{let ok:Bool}
var proof=false
func command(_ file:URL,_ args:[String],timeout:Double)->Probe{
    precondition(file.lastPathComponent=="PadProof")
    return Probe(ok:proof)
}
struct LANPeer:Equatable{static var saved:Self?=Self()}
struct RememberedPad{
    let mac="host",tablet="tablet"
    static var system:String?="host"
    static func currentMac()->String?{system}
    static func read()->Self?{Self()}
    static func hostDigest(_ s:String)->[UInt8]{[UInt8](repeating:4,count:32)}
}
enum TouchBinding {case gone,pending,ambiguous,rejected,linked}
class TouchAttachment {
    static var state=TouchBinding.gone
    static var listening=false
    init(descriptor:Data,target:String,expectedPeer:String?){
        precondition(expectedPeer=="tablet" && descriptor.count==247)
    }
    func arm()->Bool {
        precondition(!Self.listening && Self.state == .gone)
        Self.listening=true;Self.state = .pending;return true
    }
    func existing()->TouchBinding{Self.state}
    func read()->TouchBinding{Self.state}
    func stop(){Self.listening=false}
}
class AirTouchRequest{
    var armed=false,cancelled=false,reply:Bool?
    func arm(_ d:Data){
        precondition(!armed && !cancelled && TouchAttachment.listening && d.count==32)
        armed=true
    }
    func finish(_ ok:Bool){
        if cancelled{return}
        precondition(reply==nil && (!ok || armed))
        reply=ok;cancelled=true
    }
}
class AirTouchLink{
    static var last:AirTouchLink?
    static var starts=0,failStart=false
    let invoke:(AirTouchRequest)->Void
    let failure:(String)->Void
    var open=false
    var hasListener:Bool{open}
    var sent:AirTouchRequest?
    init(peer:LANPeer,onRequest:@escaping (AirTouchRequest)->Void,onFailure:@escaping (String)->Void){
        invoke=onRequest;failure=onFailure;Self.last=self
    }
    func start(){
        Self.starts+=1
        if Self.failStart {failure("bind failed")} else {open=true}
    }
    func stop(){open=false;sent?.cancelled=true}
    static func tap()->AirTouchRequest{
        let j=AirTouchRequest()
        let live=last!
        precondition(live.open)
        live.sent=j;live.invoke(j)
        return j
    }
}
@main enum Tests {
    static func wait(_ predicate:()->Bool){
        let until=Date().addingTimeInterval(3)
        while !predicate() && Date()<until{RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        precondition(predicate())
    }
    static func main(){
        guard #available(macOS 27.0,*) else{print("SKIP Bluetooth display support requires macOS 27");return}
        let owner=Coordinator(),controller=AirPlayTouch(owner)
        owner.active=true
        controller.sync()
        precondition(owner.model.air==nil && AirTouchLink.last==nil)
        owner.active=false
        AirDisplay.count=2;controller.sync()
        precondition(AirTouchLink.last==nil)
        AirDisplay.count=1;LANPeer.saved=nil;controller.sync()
        precondition(AirTouchLink.last==nil)
        LANPeer.saved=LANPeer();NativeTrial.consoleReady=false;controller.sync()
        precondition(AirTouchLink.last==nil)
        NativeTrial.consoleReady=true;controller.sync()
        precondition(owner.model.air?.step == .ready && !TouchAttachment.listening)
        RememberedPad.system="wrong host"
        let wrong=AirTouchLink.tap();wait{wrong.reply==false}
        precondition(!wrong.armed)
        RememberedPad.system="host"
        TouchAttachment.state = .linked
        let conflict=AirTouchLink.tap();wait{conflict.reply==false}
        precondition(!conflict.armed)
        print("PASS no USB overlap, ambiguity, missing pair, lock, host mismatch and pre-existing HID")
        for scenario in 0...6 {
            TouchAttachment.state = .gone;controller.sync()
            let job=AirTouchLink.tap()
            wait{job.armed}
            precondition(job.reply==nil && owner.model.air?.step == .connecting)
            switch scenario {
            case 0:job.cancelled=true
            case 1:TouchAttachment.state = .ambiguous
            case 2:AirDisplay.index+=1
            case 3:NativeTrial.consoleReady=false
            case 4:LANPeer.saved=nil
            case 5:TouchAttachment.state = .gone
            default:
                TouchAttachment.state = .linked
                RunLoop.main.run(until:Date().addingTimeInterval(0.35))
                precondition(job.reply==nil)
                proof=true
            }
            wait{!TouchAttachment.listening}
            precondition(scenario==6 ? job.reply==true:job.reply != true)
            NativeTrial.consoleReady=true;LANPeer.saved=LANPeer()
        }
        precondition(owner.model.air?.step == .linked)
        TouchAttachment.state = .gone;controller.sync()
        precondition(owner.model.air?.step == .ready)
        let ending=AirTouchLink.tap()
        wait{ending.armed}
        AirDisplay.count=0;controller.sync()
        precondition(!TouchAttachment.listening && AirTouchLink.last?.open==false && ending.cancelled && owner.model.air==nil)
        print("PASS cancellation, conflicting HID, display replacement, lock, unpair, device loss, stale proof, late capability, success and teardown")
        TouchAttachment.state = .gone;AirDisplay.count=1;AirTouchLink.failStart=true
        let before=AirTouchLink.starts
        controller.sync()
        for (i,delay) in [1.0,2.0,4.0].enumerated(){
            for _ in 0..<20 {controller.sync()}
            precondition(AirTouchLink.starts==before+i+1 && !TouchAttachment.listening)
            ProcessInfo.offset+=delay;controller.sync()
        }
        ProcessInfo.offset+=3600;controller.sync()
        precondition(AirTouchLink.starts==before+4 && owner.model.air?.step == .unavailable("bind failed"))
        AirTouchLink.failStart=false;controller.retry()
        let channel=AirTouchLink.last!
        precondition(channel.open && owner.model.air?.step == .ready)
        channel.failure("sign failed");controller.sync()
        precondition(channel.open && AirTouchLink.last===channel && !TouchAttachment.listening)
        let interrupted=AirTouchLink.tap();wait{interrupted.armed}
        channel.stop();channel.failure("listener failed");controller.sync()
        precondition(interrupted.cancelled && !TouchAttachment.listening && AirTouchLink.last===channel)
        TouchAttachment.state = .gone;ProcessInfo.offset+=1;controller.sync()
        precondition(AirTouchLink.last !== channel && AirTouchLink.last?.open==true && AirTouchLink.last?.sent==nil)
        precondition(owner.model.air?.step == .ready && !TouchAttachment.listening)
        let recovered=AirTouchLink.tap();wait{recovered.armed}
        controller.stop()
        precondition(recovered.cancelled && !TouchAttachment.listening)
        print("PASS bounded listener retry, manual reset, request-only errors, no HID replay and fresh tablet request")
    }
}
