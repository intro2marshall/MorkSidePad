import Foundation
import Security

// Run against a nonpersistent key. This binary never calls vault.key(create:)
// or the installed app and must not look up or change any keychain item.
@main enum ServiceTests {
    static func ephemeral()->SecKey {
        SecKeyCreateRandomKey([kSecAttrKeyType as String:kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String:256,kSecAttrIsPermanent as String:false] as CFDictionary,nil)!
    }
    static func main() throws {
        let temp=ephemeral(),pub=SecKeyCopyPublicKey(temp)!
        let vault=PairVault(),check=try vault.answer(.check)
        precondition(check==PairServiceRequest.ready)
        let point=try PairVault.answer(.point,using:temp)
        let message=Data("MSP1".utf8)+Data(repeating:1,count:64)+point
        let valid:[PairServiceRequest] = [.check,.point,.enroll(message),
            .challenge(Data("PSA1".utf8)+Data(repeating:2,count:32)),
            .challenge(Data("PSW1".utf8)+Data(repeating:3,count:32))]
        var rejected=0
        for r in valid {
            let frame=r.packet
            precondition(PairServiceRequest.parse(frame)==r)
            for length in 0..<frame.count {
                precondition(PairServiceRequest.parse(Data(frame.prefix(length)))==nil)
                rejected+=1
            }
            for tail in [Data([0]),Data(repeating:55,count:200)] {
                precondition(PairServiceRequest.parse(frame+tail)==nil)
                rejected+=1
            }
            let response=try PairVault.answer(r,using:temp)
            precondition(r.accepts(response) && !r.accepts(response+Data([0])))
            if frame.count>1 {
                let evidence=Data(frame.dropFirst())
                precondition(SecKeyVerifySignature(pub,.ecdsaSignatureMessageX962SHA256,
                    evidence as CFData,response as CFData,nil))
                var malformed=frame
                malformed[1]=0
                precondition(PairServiceRequest.parse(malformed)==nil)
                rejected+=1
            }
        }
        for i in UInt8(4)...UInt8(255) {
            precondition(PairServiceRequest.parse(Data([i]))==nil)
            rejected+=1
        }
        let swap=try PairVault.answer(.point,using:ephemeral())
        let wrong=Data(message.prefix(68))+swap
        precondition((try? PairVault.answer(.enroll(wrong),using:temp))==nil)
        precondition((try? PairVault.answer(.challenge(message),using:temp))==nil)
        precondition((try? PairVault.answer(.challenge(Data("PSE1".utf8)+Data(repeating:4,count:32)),using:temp))==nil)
        precondition((try? PairClient.request(.check,active:{false}))==nil)
        precondition(!PairTrust.linked(parent:getppid(),child:getpid()))
        precondition(!PairTrust.trustedExecutable(Bundle.main.executableURL!))
        print("PASS isolated Wi-Fi protocol, both session types, public-key binding, \(rejected) malformed frames and unrelated caller rejection")
    }
}
