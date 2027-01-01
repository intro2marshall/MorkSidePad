import Foundation

/// Probe only Android version, model and the negotiated display. These labels
/// are presentation hints. APK receipt and direct-input verification are separate.
struct USBTablet {
    let name: String
    let gestureEligible: Bool
    let panel: PadPanel?
    let rates: [Int]
    let code: Int
    let busy:Bool
    var transportID:UInt64?=nil
    var available:Bool {code>0 && (code<300 || (panel != nil && !rates.isEmpty))}

    static func transport(in listing:String,matching path:String)->UInt64? {
        guard path.hasPrefix("usb:"),path.count>4,listing.utf8.count<65536 else{return nil}
        let attached=listing.split(separator:"\n").map{$0.split(whereSeparator:{$0.isWhitespace})}
            .filter{$0.dropFirst(2).contains(where:{$0.hasPrefix("usb:")})}
        guard attached.count==1,let row=attached.first,row[1]=="device",row.dropFirst(2).contains(Substring(path)) else{return nil}
        let ids=row.dropFirst(2).filter{$0.hasPrefix("transport_id:")}
        guard ids.count==1,let field=ids.first,let id=UInt64(field.dropFirst("transport_id:".count)),id>0 else{return nil}
        return id
    }

    static func inspect(_ client: Receiver,transportID:UInt64?=nil,waitForIdle:Bool=false) -> USBTablet {
        func property(_ key:String) -> String { usb(["shell","getprop",key],timeout:2,transportID:transportID).output }
        let device = property("ro.product.device")
        let model = property("ro.product.model")
        let xiaomi = device=="liuqin" && model=="23046RP50C"
        let eligible = xiaomi && property("ro.build.version.incremental")=="OS3.0.7.0.VMYCNXM"
        let label = model.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.union(CharacterSet(charactersIn:" -_.")).contains($0) }
            && (1...60).contains(model.utf8.count) ? model : "Android 平板"
        let version = client.versionCode(transportID:transportID) ?? 0
        var caps: (PadPanel,[Int])?
        var busy=false
        if client == .touch && version >= 300 {
            let deadline=ProcessInfo.processInfo.systemUptime+6
            while true {
                let result = usb(["shell","am","broadcast","-a","local.padside.touch.DISPLAY_CAPS",
                                  "-n","local.padside.touch/.DisplayCaps"],timeout:4,transportID:transportID)
                guard result.ok else{caps=nil;break}
                busy=result.output.contains("Broadcast completed: result=28,")
                caps=parse(result.output.replacingOccurrences(of:"result=28,",with:"result=27,"))
                guard busy,waitForIdle,transportID != nil,caps != nil,ProcessInfo.processInfo.systemUptime<deadline else{break}
                Thread.sleep(forTimeInterval:0.28)
            }
        }
        return USBTablet(name:xiaomi ? "Xiaomi Pad 6 Pro":label,gestureEligible:eligible,
                         panel:caps?.0 ?? (xiaomi && version<300 ? .xiaomi:nil),rates:caps?.1 ?? [],code:version,busy:busy,transportID:transportID)
    }

    static func parse(_ reply:String)->(PadPanel,[Int])? {
        guard reply.utf8.count<=2048,let line=reply.split(separator:"\n").last,
              line.hasPrefix("Broadcast completed: result=27, data=\""),
              let raw=line.split(separator:"\"").dropFirst().first else{return nil}
        let fields=raw.split(separator:",",omittingEmptySubsequences:false)
        guard fields.count==4,let w=Int(fields[0]),let h=Int(fields[1]),let d=Int(fields[2]),w>=h,
              let panel=PadPanel(width:w,height:h,dpi:d) else{return nil}
        let modes=fields[3].split(separator:"|",omittingEmptySubsequences:false)
        guard !modes.isEmpty,modes.count<=128 else{return nil}
        var rates=Set<Int>()
        for mode in modes {
            guard let rate=Int(mode),(30...999).contains(rate) else{return nil}
            rates.insert(min(rate,144))
            if rate>144 {rates.insert(60)}
        }
        return (panel,rates.sorted())
    }

    // Scope rate preferences to model capabilities. Two tablets are never
    // granted control merely because they have the same model or dimensions.
    var rateKey:String { "display.maxHz." + name }
    func selectedRate()->Int {
        let preferred=UserDefaults.standard.integer(forKey:rateKey)
        return rates.contains(preferred) ? preferred : rates.last ?? 144
    }
}

/// The tablet asks for confirmation before switching away from a different
/// computer. Only that explicit state extends the normal first-frame deadline.
struct USBStartup {
    enum Step {case wait, confirm, ready, timeout}
    let start:TimeInterval
    private(set) var pending=false
    private var deadline:TimeInterval
    init(start:TimeInterval){self.start=start;deadline=start+9}
    mutating func receive(result:Int,now:TimeInterval)->Step {
        guard now<=deadline else{return .timeout}
        if result==26 {return .ready}
        if result==30 {
            pending=true
            deadline=start+52
            return .confirm
        }
        // After accepting, the endpoint can briefly be unavailable while it
        // negotiates a Surface and delivers the first hardware-decoded frame.
        if pending {pending=false; deadline=min(start+55,now+8)}
        return .wait
    }
}

final class USBRequest {
    private let lock=NSLock()
    private var cancelled=false
    func cancel(){lock.lock(); cancelled=true; lock.unlock()}
    var stopped:Bool {lock.lock();defer{lock.unlock()};return cancelled}
}
