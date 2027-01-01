import Foundation
import CryptoKit

// The phone's normal receiver reads from 127.0.0.1. This small clock bridge
// stays within the authorised USB session, with no Android app installation.
struct USBLink {
    let viewerPort: UInt16
    let transport: Process?
    let reverseName: String
    var transportID: UInt64? = nil
}

func abstractPort(_ p: UInt16) -> String { "localabstract:padside_usb_\(p)" }
func hasReverse(_ name: String, _ port: UInt16, transportID:UInt64?=nil) -> Bool {
    usb(["reverse","--list"],timeout:3,transportID:transportID).output.split(separator:"\n").contains {
        $0.hasSuffix(" \(name) tcp:\(port)")
    }
}
func removeReverse(_ name: String, _ port: UInt16, transportID:UInt64?=nil) {
    if hasReverse(name,port,transportID:transportID) {
        _=usb(["reverse","--remove",name],timeout:3,transportID:transportID)
    }
}
func pacedUSB(_ hostPort: UInt16,transportID:UInt64) -> USBLink? {
    func send(_ args:[String],timeout:Double=9)->ResultText{usb(args,timeout:timeout,transportID:transportID)}
    let query=send(["shell","getprop","ro.product.cpu.abi"],timeout:2)
    let relay=["arm64-v8a":"arm64","armeabi-v7a":"arm","x86_64":"amd64"]
    guard query.ok,let suffix=relay[query.output],
          let bin=Bundle.main.url(forResource:"PadStream-"+suffix,withExtension:nil),
          let bytes=try? Data(contentsOf:bin) else {return nil}
    let hash=SHA256.hash(data:bytes).map{ String(format:"%02x",$0) }.joined()
    let path="/data/local/tmp/padside-usb-\(hostPort)-\(UUID().uuidString)"
    let name=abstractPort(hostPort)
    // Never overwrite a file or an existing ADB reverse owned by another process.
    guard send(["shell","test","!","-e",path]).ok,
          send(["push",bin.path,path],timeout:12).ok else {return nil}
    defer { _=send(["shell","rm","--",path],timeout:3) }
    guard send(["shell","sha256sum",path]).output.split(separator:" ").first.map(String.init)==hash,
          send(["shell","chmod","700",path]).ok,
          send(["reverse","--no-rebind",name,"tcp:\(hostPort)"]).ok else {return nil}
    let log=logDir.appendingPathComponent("transport.log")
    let p=Process()
    do {
        try Data().write(to:log,options:.atomic)
        let out=try FileHandle(forWritingTo:log)
        defer {try? out.close()}
        p.executableURL=adb
        p.arguments=["-t",String(transportID),"shell","-T",path,String(hostPort),"0",String(pacingMS)]
        p.standardInput=FileHandle.nullDevice
        p.standardOutput=out
        p.standardError=out
        try p.run()
        for _ in 0..<52 {
            if !p.isRunning {break}
            if let report=try? String(contentsOf:log,encoding:.utf8),
               let line=report.split(separator:"\n").first, line.hasPrefix("READY "),
               let viewer=UInt16(line.dropFirst(6)), viewer > 1024 {
                return USBLink(viewerPort:viewer,transport:p,reverseName:name,transportID:transportID)
            }
            Thread.sleep(forTimeInterval:0.065)
        }
    } catch { /* a direct USB link is still usable if this transport is unavailable */ }
    if p.isRunning {p.terminate()}
    removeReverse(name,hostPort,transportID:transportID)
    return nil
}

func connectUSB(_ hostPort: UInt16,_ client:Receiver) -> USBLink? {
    guard let id=usbTransportID() else{return nil}
    return connectUSB(hostPort,client,transportID:id)
}
func connectUSB(_ hostPort: UInt16,_ client:Receiver,transportID:UInt64) -> USBLink? {
    guard usbTransportID()==transportID,isTablet(transportID:transportID),
          client.verified(transportID:transportID) else{return nil}
    if let link=pacedUSB(hostPort,transportID:transportID) {return link}
    let target="tcp:\(hostPort)"
    guard usb(["reverse","--no-rebind",target,target],transportID:transportID).ok else {return nil}
    return USBLink(viewerPort:hostPort,transport:nil,reverseName:target,transportID:transportID)
}

// An activity launch only proves Android accepted the intent. The 2.6 viewer
// confirms that this exact USB socket has already displayed a frame.
func startConfirmedUSB(_ link:USBLink, _ client:Receiver, request:USBRequest?=nil,
                       confirm:((Bool)->Void)?=nil)->Bool {
    guard request?.stopped != true else{return false}
    guard let id=link.transportID,link.transport?.isRunning != false,client.start(link.viewerPort,restart:true,transportID:id) else{return false}
    guard client == .touch else{return true}
    guard let version=client.versionCode(transportID:id) else{return false}
    guard version>=16 else{return true}
    var timer=USBStartup(start:ProcessInfo.processInfo.systemUptime)
    let args=["shell","am","broadcast","--receiver-registered-only",
              "-a","local.padside.touch.CHECK_USB","-p",client.rawValue,
              "--ei","port",String(link.viewerPort)]
    var confirmed=false
    defer {
        if !confirmed && (timer.pending || request?.stopped==true) {
            _=usb(args+["--ez","cancel","true"],timeout:1.5,transportID:id)
        }
    }
    while request?.stopped != true {
        guard link.transport?.isRunning != false else{return false}
        let result=usb(args,timeout:1.5,transportID:id)
        let prefix="Broadcast completed: result="
        let line=result.output.split(separator:"\n").last
        let status=result.ok && line?.hasPrefix(prefix)==true ? Int(line!.dropFirst(prefix.count)) ?? 0:0
        let prior=timer.pending
        switch timer.receive(result:status,now:ProcessInfo.processInfo.systemUptime) {
        case .ready:confirmed=true;return true
        case .timeout:return false
        case .confirm,.wait:
            if timer.pending != prior {confirm?(timer.pending)}
            Thread.sleep(forTimeInterval:timer.pending ? 0.4:0.15)
        }
    }
    return false
}

// Keep Android alive when retiring a single tunnel. Run on the same serial
// queue as creation, otherwise a rapid return to USB may collide with removal.
func retireTunnel(_ link:USBLink, _ hostPort:UInt16){
    if let p=link.transport,p.isRunning {p.terminate()}
    removeReverse(link.reverseName,hostPort,transportID:link.transportID)
}
