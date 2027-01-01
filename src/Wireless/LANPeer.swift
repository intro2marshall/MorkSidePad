import Foundation
import Security
import CryptoKit
import Darwin

enum PairError:Error {
    case usb, localKey, openPad, mismatched, invalid
    var message:String {
        switch self {
        case .usb:return "请接好 Type-C，让平板保持显示 MorkSidePad，再进行配对。"
        case .localKey:return "无法使用这台 Mac 的配对密钥。请检查本机钥匙串。"
        case .openPad:return "请确认平板已连上 Wi-Fi 并保持 MorkSidePad 在前台。切换电脑时，请在平板确认。"
        case .mismatched:return "这台平板与原配对不符。请先移除旧配对，再重新配对。"
        case .invalid:return "配对未通过，已保留原连接。"
        }
    }
}

// Only a signed, short-lived service handles the installed release identity.
// Do not fall back to requesting this key from a rebuilt UI on failure.
enum PairIdentity {
    private static func send(_ request:PairServiceRequest,active:()->Bool)throws->Data {
        do { return try PairClient.request(request,active:active) }
        catch {throw PairError.localKey}
    }
    static func approveEnrollment(_ data:Data,active:()->Bool)throws->Data {try send(.enroll(data),active:active)}
    static func publicPoint(active:()->Bool)throws->Data {try send(.point,active:active)}
    static func signChallenge(_ data:Data,active:()->Bool)throws->Data {try send(.challenge(data),active:active)}
}

struct LANPeer:Codable,Equatable {
    let address:String
    let port:UInt16
    let fingerprint:Data
    // Optional for pre-2.6.2 pairings. This public identifier lets the receiver
    // allow time for the system prompt. Only a signed challenge grants access.
    var clientHint:Data?
    var deviceName:String?
    static func displayName(_ text:String?)->String? {
        guard let value=text?.trimmingCharacters(in:.whitespaces),!value.isEmpty,value.utf8.count<=64 else{return nil}
        let allowed=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:" -_.()+"))
        return value.unicodeScalars.allSatisfy(allowed.contains) ? value:nil
    }
    var service:String{"padside-"+fingerprint.prefix(6).map{String(format:"%02x",$0)}.joined()}
    private static let pref="lan.paired-tablet-v1"
    static var saved:Self? {
        guard let data=UserDefaults.standard.data(forKey:pref),
              let value=try? JSONDecoder().decode(Self.self,from:data),value.valid else{return nil}
        return value
    }
    var valid:Bool {
        guard port>1024,fingerprint.count==32,fingerprint.contains(where:{$0 != 0}) else{return false}
        let parts=address.split(separator:".",omittingEmptySubsequences:false)
        let a=parts.compactMap{UInt8($0)}
        guard parts.count==4,a.count==4,a.map(String.init).joined(separator:".")==address else{return false}
        return a[0]==10 || (a[0]==172 && (16...31).contains(a[1])) || (a[0]==192 && a[1]==168)
    }
    static func unpack(_ bytes:[UInt8]) throws->Self {
        guard bytes.count==42,bytes.prefix(4).elementsEqual("PAD1".utf8) else{throw PairError.invalid}
        let peer=Self(address:bytes[36..<40].map(String.init).joined(separator:"."),
                      port:UInt16(bytes[40])<<8 | UInt16(bytes[41]),fingerprint:Data(bytes[4..<36]))
        guard peer.valid else{throw PairError.invalid}
        return peer
    }
    func save() throws {
        guard valid else{throw PairError.invalid}
        if let old=Self.saved,old.fingerprint != fingerprint {throw PairError.mismatched}
        // Public identifiers and the last-known private endpoint only.
        UserDefaults.standard.set(try JSONEncoder().encode(self),forKey:Self.pref)
    }
    static func forget(){UserDefaults.standard.removeObject(forKey:pref)}
    func sign(_ data:Data,active:()->Bool)throws->Data {
        guard valid,data.count==36,data.starts(with:"PSW1".utf8) else{throw PairError.invalid}
        return try PairIdentity.signChallenge(data,active:active)
    }
    func signAirTouch(_ data:Data,active:()->Bool)throws->Data {
        guard valid,data.count==36,data.starts(with:"PSA1".utf8) else{throw PairError.invalid}
        return try PairIdentity.signChallenge(data,active:active)
    }
    static func pair(viewer:UInt16,transportID:UInt64,valid:()->Bool)throws->Self {
        guard valid(),viewer>1024,usbTransportID()==transportID,isTablet(transportID:transportID),
              Receiver.touch.verified(transportID:transportID),Receiver.touchIsFront(transportID:transportID),
              let version=Receiver.touch.versionCode(transportID:transportID),version>=16,valid(),
              let pipe=USBListener() else{throw PairError.usb}
        let point=try PairIdentity.publicPoint(active:valid)
        let oneUse=UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:"")
        let name="localabstract:padside_lan_"+oneUse
        guard valid(),usb(["reverse","--no-rebind",name,"tcp:\(pipe.port)"],timeout:3,transportID:transportID).ok else{throw PairError.usb}
        defer{removeReverse(name,pipe.port,transportID:transportID)}
        guard valid(),usb(["shell","am","broadcast","--receiver-registered-only","-a","local.padside.touch.PAIR_LAN",
                           "-p",Receiver.touch.rawValue,"--ei","port",String(viewer),
                           "--ei","device_family",String(LANEnrollment.computerFamily),"--es","session",oneUse],timeout:4,transportID:transportID).ok,
              pipe.acceptGreeting(Array(("PW01"+oneUse).utf8),timeout:4,keepGoing:valid),valid() else{throw PairError.openPad}
        // With an additional computer the tablet must ask before switching.
        guard point.withUnsafeBytes({Darwin.send(pipe.peer,$0.baseAddress!,point.count,0)})==point.count
            else{throw PairError.usb}
        let deadline=ProcessInfo.processInfo.systemUptime + (version>=300 ? 63:6)
        var reply=[UInt8](repeating:0,count:42),n=0
        while n<42 && valid() && ProcessInfo.processInfo.systemUptime<deadline {
            var slot=pollfd(fd:pipe.peer,events:Int16(POLLIN),revents:0)
            let result=Darwin.poll(&slot,1,140)
            if result==0 || (result<0 && errno==EINTR) {continue}
            guard result>0 else{throw PairError.openPad}
            let received=reply.withUnsafeMutableBytes{Darwin.recv(pipe.peer,$0.baseAddress!.advanced(by:n),42-n,MSG_DONTWAIT)}
            if received<0 && (errno==EAGAIN || errno==EINTR) {continue}
            guard received>0 else{throw PairError.openPad}
            n+=received
        }
        guard n==42,valid(),usbTransportID()==transportID else{throw PairError.openPad}
        var peer=try unpack(reply)
        if version>=18 {
            peer.clientHint=Data(SHA256.hash(data:point))
        }
        return peer
    }
}
