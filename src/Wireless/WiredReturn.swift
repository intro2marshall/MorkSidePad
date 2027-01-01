import Foundation
import Darwin

/// Run on the serial USB queue. Never launch an Activity here. A response
/// from an installed APK alone cannot identify the active Wi-Fi session.
enum WiredReturn {
    enum Result {
        case unchanged(String)
        case accepted(USBLink,USBTablet)
        case failed
    }

    static func execute(_ n:UInt16,_ request:LANReturnTicket,continuing:()->Bool={true},mayCommit:()->Bool)->Result {
        defer{request.cancel()}
        let check=Result.unchanged("请用 USB 连接正在投屏的平板，解锁并保持全屏。")
        let unmatched=Result.unchanged("无法确认 USB 和无线是同一台平板的当前会话。")
        let changed=Result.unchanged("设备或投屏状态已变化，已取消切换。")
        guard n>1024,request.valid(),let id=usbTransportID(),
              isTablet(transportID:id),Receiver.touch.verified(transportID:id),
              let code=Receiver.touch.versionCode(transportID:id),code>=300,
              request.valid(),let pipe=USBListener() else{return check}
        let name="localabstract:morkside_return_"+request.route
        guard usb(["reverse","--no-rebind",name,"tcp:\(pipe.port)"],timeout:3,transportID:id).ok else{return check}
        defer{removeReverse(name,pipe.port,transportID:id)}
        guard request.valid(),usbTransportID()==id else{return changed}
        let probe=usb(["shell","am","broadcast","--receiver-registered-only",
                       "-a","local.padside.touch.RETURN_USB","-p",Receiver.touch.rawValue,
                       "--es","route",request.route],timeout:3,transportID:id)
        guard probe.ok,probe.output.split(separator:"\n").contains("Broadcast completed: result=38"),
              pipe.acceptGreeting(Array(("MSR1"+request.route).utf8),timeout:2,keepGoing:request.valid)
              else{return unmatched}
        var first=[UInt8](repeating:0,count:16)
        guard Darwin.recv(pipe.peer,&first,16,MSG_WAITALL)==16,
              request.match(Data(first)) else{return unmatched}
        // A is expected to be busy displaying this Mac over Wi-Fi. Only A's
        // Activity can decide whether this particular session can switch.
        guard usbTransportID()==id,request.valid() else{return changed}
        let tablet=USBTablet.inspect(.touch,transportID:id)
        guard tablet.transportID==id,tablet.available,tablet.code==code,request.valid(),
              let prepared=connectUSB(n,.touch,transportID:id) else{return check}
        var handedOff=false
        defer{if !handedOff {retireTunnel(prepared,n)}}
        var timeout=timeval(tv_sec:2,tv_usec:400000)
        guard prepared.transportID==id,prepared.transport?.isRunning != false,
              setsockopt(pipe.peer,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))==0,
              hasReverse(prepared.reverseName,n,transportID:id),
              usbTransportID()==id,request.valid(),mayCommit(),
              let command=request.command(port:prepared.viewerPort,rate:tablet.selectedRate()),
              command.withUnsafeBytes({Darwin.send(pipe.peer,$0.baseAddress!,command.count,0)})==command.count
              else{return changed}

        // The tablet closes the old Wi-Fi socket *before* returning success.
        // Its EOF cannot be used to decide whether the switch was accepted.
        var reply:UInt8=0
        let received=Darwin.recv(pipe.peer,&reply,1,0)==1
        if received && reply != 1 {return changed}
        let deadline=ProcessInfo.processInfo.systemUptime+7
        repeat {
            guard continuing(),prepared.transport?.isRunning != false,usbTransportID()==id else{break}
            let status=usb(["shell","am","broadcast","--receiver-registered-only",
                            "-a","local.padside.touch.CHECK_USB","-p",Receiver.touch.rawValue,
                            "--ei","port",String(prepared.viewerPort),"--es","route",request.route],
                           timeout:1.5,transportID:id)
            if status.ok,status.output.split(separator:"\n").contains("Broadcast completed: result=26"),
               usbTransportID()==id,prepared.transport?.isRunning != false,
               hasReverse(prepared.reverseName,n,transportID:id) {
                handedOff=true
                return .accepted(prepared,tablet)
            }
            Thread.sleep(forTimeInterval:0.15)
        }while ProcessInfo.processInfo.systemUptime<deadline
        return received ? .failed:changed
    }
}
