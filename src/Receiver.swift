import Foundation

/// Launch only verified receivers. Updates run separately over authorized USB.
enum Receiver:String {
    case standard="local.macextend"
    case touch="local.padside.touch"
    var component:String{rawValue+(self == .touch ? "/.DisplayActivity":"/.MainActivity")}
    static let trialDigest="b7c7ef63de261ba9c046e4a2d0a2fe2a1bf32b12a53a878fbbfd247c4f2d0ffd" // 2.2.1
    var supportedDigests:Set<String>{
        switch self {
        case .standard:return ["ba1063a0791fd335552cd703309f70e647598296fd91dbed388721bc690e8850"]
        case .touch:return [Self.trialDigest,
            "866e0ac600a0b66fd68dbf6ae336f9b66e779eb60a1d0b90dba5bac96ee82e75", // 2.2
            "00b1731feeae7987b13362acfd92127dc639a5cb8b99838b039dc8cdb024d017", // 2.0
            "e53a4a06e0e8d58decf8e2d0b6936d308279992e401bbda3a1fed2a88e1e65f7"  // 1.3
        ]
        }
    }
    static func trialProtocol(_ digest:String)->Int? {
        if digest==trialDigest{return 22}
        guard ReceiverReceipt.fixedHex(digest,count:64) else{return nil}
        if let url=Bundle.main.url(forResource:"PadTouch",withExtension:"sha256"),
           let release=try? String(contentsOf:url,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines),
           digest==release {return 23}
        if let url=Bundle.main.url(forResource:"CompatibleReceivers",withExtension:"sha256"),
           let verified=try? String(contentsOf:url,encoding:.utf8),
           verified.split(separator:"\n").contains(where:{String($0)==digest}) {return 23}
        return ReceiverReceipt.allowed(digest) ? 23:nil
    }
    var verified:Bool{verified(transportID:nil)}
    func verified(transportID:UInt64?)->Bool {
        guard let digest=installedDigest(transportID:transportID) else{return false}
        return supportedDigests.contains(digest) || (self == .touch && Self.trialProtocol(digest) != nil)
    }
    var installedDigest:String?{installedDigest(transportID:nil)}
    func installedDigest(transportID:UInt64?)->String? {
        let result=usb(["shell","pm","path",rawValue],transportID:transportID)
        let paths=result.output.split(separator:"\n")
        guard result.ok,paths.count==1,let path=paths.first,
              path.hasPrefix("package:/data/app/"),path.hasSuffix("/base.apk") else{return nil}
        let filename=String(path.dropFirst("package:".count))
        let safe=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789./_-+=~")
        guard filename.unicodeScalars.allSatisfy({safe.contains($0)}) else{return nil}
        guard let digest=usb(["shell","sha256sum",filename],transportID:transportID).output.split(separator:" ").first else{return nil}
        return String(digest)
    }
    static func supportsRecall()->Bool{(Receiver.touch.versionCode ?? 0)>=7}
    var versionCode:Int?{versionCode(transportID:nil)}
    func versionCode(transportID:UInt64?)->Int? {
        let v=usb(["shell","dumpsys package \(rawValue) | grep versionCode= | head -1"],timeout:4,transportID:transportID)
        guard v.ok,v.output.hasPrefix("versionCode="),let part=v.output.split(separator:" ").first,
              let number=Int(part.dropFirst(12)) else{return nil}
        return number
    }
    static func touchIsFront(transportID:UInt64?=nil)->Bool{
        let focus=usb(["shell","dumpsys window | grep mCurrentFocus= | head -1 | grep -F 'local.padside.touch/local.padside.touch.DisplayActivity' | wc -l"],timeout:4,transportID:transportID)
        return focus.ok && focus.output=="1"
    }
    static func preferred(transportID:UInt64?=nil)->Receiver?{
        if Receiver.touch.verified(transportID:transportID) {return .touch}
        return Receiver.standard.verified(transportID:transportID) ? .standard:nil
    }
    func start(_ port:UInt16,restart:Bool,transportID:UInt64?=nil)->Bool{
        guard let version=versionCode(transportID:transportID),version>0 else{return false}
        // ADB launch is delivery, not consent to retire another computer.
        // Both generations accept a changed port in onNewIntent.
        var flags=["shell","am","start","--activity-single-top","-W","-n",component,"--ei","port",String(port)]
        if self == .touch && version>=300 {
            var info=USBTablet.inspect(self,transportID:transportID)
            guard info.available else{return false}
            if restart && info.busy {
                // A user-initiated Wi-Fi → USB handoff may still be releasing
                // the old decoder. Never interrupt it if it stays occupied.
                for _ in 0..<6 where info.busy {
                    Thread.sleep(forTimeInterval:0.28)
                    info=USBTablet.inspect(self,transportID:transportID)
                    guard info.available else{return false}
                }
                guard !info.busy else{return false}
            }
            if let hint=LANPeer.saved?.clientHint, hint.count==32 {
                flags+=["--es","computer_id",hint.prefix(6).map{String(format:"%02X",$0)}.joined()]
            }
            flags+=["--ei","max_fps",String(info.selectedRate())]
        }
        let result=usb(flags,timeout:restart ? 8:5,transportID:transportID)
        return result.ok && result.output.contains("Status: ok")
    }
}
