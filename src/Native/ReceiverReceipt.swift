import Foundation
import Security
import CryptoKit

/// Independently shipped APKs are authorized by a signed, codeless receipt.
/// Trust only the local identity pinned in the sealed Mac app. Do not load any
/// code from Application Support, or accept a self-declared digest as a pin.
enum ReceiverReceipt {
    static let identifier="local.padside.xiaomi6pro.receiver"
    static func fixedHex(_ value:String,count:Int)->Bool {
        value.utf8.count==count && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)||(65...70).contains($0)}
    }
    static func allowed(_ digest:String)->Bool {
        guard fixedHex(digest,count:64),
              let pinURL=Bundle.main.url(forResource:"Signing",withExtension:"pin"),
              let pin=try? String(contentsOf:pinURL,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines),
              let hidURL=Bundle.main.url(forResource:"PadTouch",withExtension:"hid"),
              let bytes=try? Data(contentsOf:hidURL),
              let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else{return false}
        let file=support.appendingPathComponent("PadSide/Receivers/\(digest).bundle")
        return validate(file,digest:digest,pin:pin,hid:bytes)
    }
    static func validate(_ file:URL,digest:String,pin:String,hid:Data)->Bool {
        guard fixedHex(digest,count:64),fixedHex(pin,count:40),hid.count==247,
              (try? file.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink==false else{return false}
        let rule="identifier \"\(identifier)\" and certificate root = H\"\(pin)\""
        var requirement:SecRequirement?,code:SecStaticCode?,info:CFDictionary?
        let zero=SecCSFlags(rawValue:0)
        guard SecRequirementCreateWithString(rule as CFString,zero,&requirement)==errSecSuccess,let requirement,
              SecStaticCodeCreateWithPath(file as CFURL,zero,&code)==errSecSuccess,let code,
              SecStaticCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSStrictValidate),requirement)==errSecSuccess,
              SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&info)==errSecSuccess,
              let attributes=info as? [String:Any],
              let p=attributes[kSecCodeInfoPList as String] as? [String:Any],
              p["CFBundleIdentifier"] as? String == identifier,p["CFBundlePackageType"] as? String == "BNDL",
              p["CFBundleExecutable"] == nil,p["PadSidePackage"] as? String == "local.padside.touch",
              p["PadSideProtocol"] as? Int == 23,p["PadSideDigest"] as? String == digest,
              let version=p["CFBundleVersion"] as? String,let v=Int(version),v>=5 else{return false}
        return p["PadSideHID"] as? String == SHA256.hash(data:hid).map{String(format:"%02x",$0)}.joined()
    }
}
