import Foundation

// Stand-ins for every ADB operation. No executable path, device enumeration,
// keychain or real app bundle is available to the worker in this fixture.
private final class Session {
    let mode:String
    let gate=LANReturnGate()
    var ticket:LANReturnTicket!
    var socket:UInt16=0
    var target:UInt64?=6
    var process:Process?
    var prepared=0,retired=0,cleaned=0,checked=0
    init(_ mode:String){
        self.mode=mode
        if mode=="noCable"{target=nil}
        gate.activate()
        ticket=gate.begin()!
    }
    func present(){
        let process=Process(),output=Pipe()
        process.executableURL=URL(fileURLWithPath:CommandLine.arguments[1])
        process.arguments=Array(CommandLine.arguments.dropFirst(2))+["--wired",ticket.route,String(socket),mode]
        process.standardOutput=output
        try! process.run()
        self.process=process
        let payload=output.fileHandleForReading.readData(ofLength:53)
        precondition(payload.count==53 && LANWire.size(payload.prefix(5),video:false)==48)
        gate.receive(payload.dropFirst(5))
        if mode=="cancelled" {gate.close()}
    }
}
private var test:Session!
enum Receiver:String {
    case touch="local.padside.touch"
    func verified(transportID:UInt64?)->Bool {precondition(transportID==6);return test.mode != "untrusted"}
    func versionCode(transportID:UInt64?)->Int? {precondition(transportID==6);return test.mode=="legacy" ? 22:300}
}
struct USBLink {
    let viewerPort:UInt16=52486
    let reverseName="fixture"
    let transportID:UInt64?
    let transport:Process?=nil
}
struct USBTablet {
    let transportID:UInt64?
    let available:Bool
    let code=300
    static func inspect(_ client:Receiver,transportID:UInt64?)->Self {
        precondition(transportID==6)
        return Self(transportID:transportID,available:test.mode != "unknownCaps")
    }
    func selectedRate()->Int {120}
}
struct Reply {
    let ok=true
    let output:String
}
func usbTransportID()->UInt64? {test.target}
func isTablet(transportID:UInt64?)->Bool {precondition(transportID==6);return true}
func usb(_ args:[String],timeout:Double,transportID:UInt64?)->Reply {
    precondition(transportID==6)
    if args.first=="reverse" {
        precondition(args.count==4 && args[1]=="--no-rebind")
        precondition(args[2]=="localabstract:morkside_return_"+test.ticket.route)
        test.socket=UInt16(args[3].dropFirst(4))!
        if test.mode=="swappedEarly"{test.target=7}
        return Reply(output:"")
    }
    precondition(args.prefix(5).elementsEqual(["shell","am","broadcast","--receiver-registered-only","-a"]))
    precondition(args[6]=="-p" && args[7]==Receiver.touch.rawValue)
    if args[5]=="local.padside.touch.RETURN_USB" {
        precondition(args.count==11 && args[8]=="--es" && args[9]=="route" && args[10]==test.ticket.route)
        if test.mode=="busy"{return Reply(output:"Broadcast completed: result=0")}
        test.present()
        return Reply(output:"Broadcast completed: result=38")
    }
    precondition(args[5]=="local.padside.touch.CHECK_USB")
    precondition(args.count==14 && args.suffix(3).elementsEqual(["--es","route",test.ticket.route]))
    precondition(args[8]=="--ei" && args[9]=="port" && args[10]=="52486")
    test.checked+=1
    if test.mode=="disconnected" {test.target=nil;return Reply(output:"")}
    return Reply(output:"Broadcast completed: result=26")
}
func removeReverse(_ name:String,_ port:UInt16,transportID:UInt64?) {
    precondition(transportID==6 && name=="localabstract:morkside_return_"+test.ticket.route && port==test.socket)
    test.cleaned+=1
}
func hasReverse(_ name:String,_ port:UInt16,transportID:UInt64?)->Bool {
    precondition(transportID==6 && port==52485 && name=="fixture")
    return test.mode != "missingReverse"
}
func connectUSB(_ port:UInt16,_ client:Receiver,transportID:UInt64)->USBLink? {
    precondition(transportID==6 && port==52485)
    test.prepared+=1
    if test.mode=="swappedLate"{test.target=7}
    if test.mode=="locked"{test.gate.close()}
    return USBLink(transportID:test.mode=="wrongTunnel" ? 7:6)
}
func retireTunnel(_ link:USBLink,_ port:UInt16){
    precondition(port==52485 && link.reverseName=="fixture")
    test.retired+=1
}

enum ReturnChecks {
    static let first=Data(repeating:12,count:16)
    static let second=Data(repeating:37,count:16)
    static func payload(_ ticket:LANReturnTicket)->Data {
        let digits=Array(ticket.route.utf8)
        precondition(digits.count==32)
        let route=Data(stride(from:0,to:32,by:2).map{
            UInt8(String(decoding:digits[$0..<$0+2],as:UTF8.self),radix:16)!
        })
        return route+first+second
    }
    static func run()throws {
        let gate=LANReturnGate()
        precondition(gate.begin()==nil)
        gate.activate()
        let ticket=gate.begin()!
        precondition(gate.begin()==nil)
        let frame=payload(ticket)
        for length in 0...255{
            let header=Data([LANWire.wiredProof,0,0,0,UInt8(length)])
            precondition((LANWire.size(header,video:false) != nil)==(length==48))
            precondition(LANWire.size(header,video:true)==nil)
        }
        precondition(!LANWire.valid(LANWire.wiredProof,frame.dropLast()))
        precondition(!LANWire.valid(LANWire.wiredProof,frame.prefix(32)+first))
        precondition(!LANWire.valid(LANWire.wiredProof,frame.prefix(32)+Data(repeating:0,count:16)))
        precondition(ticket.command(port:55555,rate:144)==nil)
        DispatchQueue.global().asyncAfter(deadline:.now()+0.04){gate.receive(frame)}
        precondition(ticket.match(first))
        precondition(ticket.command(port:55555,rate:144)==Data("USB1".utf8)+second+Data([217,3,144]))
        precondition(ticket.command(port:55555,rate:144)==nil)
        let next=gate.begin()!
        gate.receive(frame)
        precondition(!next.match(first,timeout:0.01))
        gate.receive(payload(next))
        precondition(next.command(port:55555,rate:60)==nil)
        let pending=gate.begin()!
        DispatchQueue.global().asyncAfter(deadline:.now()+0.02){gate.close()}
        let start=ProcessInfo.processInfo.systemUptime
        precondition(!pending.match(first) && ProcessInfo.processInfo.systemUptime-start<0.5)
        gate.activate()
        precondition(gate.begin()==nil)
        print("PASS wired ticket, packet boundaries, early USB greeting, stale proof, replay, cancellation")

        let cases=["noCable","legacy","untrusted","swappedEarly","busy","otherSocket","wrongProof","unknownCaps",
                   "swappedLate","wrongTunnel","missingReverse","locked","manualStop","declined","accepted",
                   "lostReceipt","disconnected"]
        for mode in cases {
            test=Session(mode)
            let result=WiredReturn.execute(52485,test.ticket){mode != "manualStop"}
            if let process=test.process {
                process.waitUntilExit()
                precondition(process.terminationStatus==0,mode)
            }
            precondition(!test.ticket.valid())
            precondition(test.cleaned==(test.socket==0 ? 0:1))
            switch result {
            case .unchanged:
                precondition(!["accepted","lostReceipt","disconnected"].contains(mode),mode)
                precondition(test.prepared==test.retired && test.checked==0)
                if ["noCable","legacy","untrusted","swappedEarly","busy","otherSocket","wrongProof","unknownCaps"].contains(mode){
                    precondition(test.prepared==0)
                }
            case .accepted(let link,let tablet):
                precondition(["accepted","lostReceipt"].contains(mode) && test.retired==0 && test.checked==1)
                precondition(link.transportID==6 && tablet.transportID==6)
            case .failed:
                precondition(mode=="disconnected" && test.checked==1 && test.retired==1)
            }
        }
        print("PASS \(cases.count) wired handoff scenarios, Java ↔ Swift loopback, wrong tablet and transport swaps fail closed")
    }
}
