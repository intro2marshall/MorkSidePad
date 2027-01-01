import Foundation

struct TrialTransport {
    let viewer:UInt16
    let reverseName:String
    let host:UInt16
    let restore:RememberedPad?
    let target:PadTarget
    let descriptor:Data
    // Called on a serial worker. All screen and UI decisions live on main.
    func run(valid:()->Bool, settings:()->[UInt8], step:(PadReply)->ContactStage, bluetoothLost:()->Void)->String {
        guard valid(),isTablet(),hasReverse(reverseName,host) else{return "请检查平板的 USB 连接。"}
        guard let digest=Receiver.touch.installedDigest,let version=Receiver.trialProtocol(digest) else{
            return "请通过 USB 更新平板端，重新连接后再试。"
        }
        if let restore {
            guard version==23,Receiver.supportsRecall(),
                  let measured=RememberedPad.capture(target,hid:descriptor),restore.allows(measured),
                  restore==RememberedPad.read() else{return "设备或显示模式不一致。请重新验证系统直触。"}
            guard Receiver.touchIsFront() else{return "平板未在副屏画面。请返回 MorkSidePad 后再恢复。"}
        }
        guard valid(),let socket=TouchPipe() else{return "无法准备触控测试。"}
        let id=UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:"")
        let name="localabstract:padside_trial_"+id
        guard usb(["reverse","--no-rebind",name,"tcp:\(socket.port)"],timeout:3).ok else{return "无法建立临时 USB 通道。"}
        defer {if isTablet(){removeReverse(name,socket.port)}}
        guard valid(),(restore == nil || Receiver.touchIsFront()),usb(["shell","am","start","--activity-single-top","-n",Receiver.touch.component,
                           "--ei","port",String(viewer),"--es","touch_trial",id],timeout:4).ok,
              socket.accept(id,version:version,keepGoing:valid) else{return "请让平板横放，保持副屏画面在前台，再开始测试。"}
        defer{ _=socket.send(.stop) }
        var command=ContactStage.waiting
        let peer=restore?.hostDigest ?? []
        guard restore==nil || peer.count==32 else{return "找不到已记住的电脑。"}
        while valid(){
            guard let reply=socket.exchange(command,layout:version==23 ? settings():[],restore:peer) else{return "平板控制通道已断开，测试已停止。"}
            if let error=reply.error{
                if reply.state==8 {bluetoothLost()}
                return error
            }
            command=step(reply)
            if command == .stop {break}
            Thread.sleep(forTimeInterval:0.14)
        }
        return "已退出系统触控。"
    }
}
