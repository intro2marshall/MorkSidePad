import Foundation
import Security

/// Only the short-lived release helper and isolated development build link
/// this implementation. A credential reference stays in the owning process.
struct PairVault {
    #if DEVELOPMENT
    private let tag=Data("local.morksidepad.development.lan-key-v1".utf8)
    #else
    private let tag=Data("local.padside.xiaomi6pro.lan-key-v1".utf8)
    #endif
    private func key(create:Bool)throws->SecKey {
        let search:[String:Any]=[
            kSecClass as String:kSecClassKey,
            kSecAttrKeyType as String:kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String:kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag as String:tag,
            kSecMatchLimit as String:kSecMatchLimitOne,
            kSecReturnRef as String:true
        ]
        var result:CFTypeRef?
        let status=SecItemCopyMatching(search as CFDictionary,&result)
        if status==errSecSuccess,let result,CFGetTypeID(result)==SecKeyGetTypeID() {return result as! SecKey}
        guard status==errSecItemNotFound,create else{throw PairServiceError.denied}
        let attributes:[String:Any]=[
            kSecAttrKeyType as String:kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String:256,
            kSecPrivateKeyAttrs as String:[
                kSecAttrIsPermanent as String:true,
                kSecAttrIsExtractable as String:false,
                kSecAttrLabel as String:"MorkSidePad · Wi-Fi",
                kSecAttrApplicationTag as String:tag
            ] as [String:Any]
        ]
        guard let value=SecKeyCreateRandomKey(attributes as CFDictionary,nil) else{throw PairServiceError.denied}
        return value
    }

    func answer(_ request:PairServiceRequest)throws->Data {
        guard PairServiceRequest.parse(request.packet)==request else{throw PairServiceError.denied}
        // An integrity check is safe when the login keychain is locked.
        if request == .check {return PairServiceRequest.ready}
        let signer=try key(create:request == .point)
        return try Self.answer(request,using:signer)
    }
    static func answer(_ request:PairServiceRequest,using signer:SecKey)throws->Data {
        guard PairServiceRequest.parse(request.packet)==request else{throw PairServiceError.denied}
        let message:Data
        switch request {
        case .check:return PairServiceRequest.ready
        case .point,.enroll:
            guard let pub=SecKeyCopyPublicKey(signer),
                  let point=SecKeyCopyExternalRepresentation(pub,nil) as Data?,
                  point.count==65,point.first==4 else{throw PairServiceError.denied}
            if case let .enroll(evidence)=request {
                guard evidence.suffix(65)==point else{throw PairServiceError.denied}
                message=evidence
            }else{return point}
        case .challenge(let payload):message=payload
        }
        guard let sig=SecKeyCreateSignature(signer,.ecdsaSignatureMessageX962SHA256,message as CFData,nil) as Data?,
              request.accepts(sig) else{throw PairServiceError.denied}
        return sig
    }
}
