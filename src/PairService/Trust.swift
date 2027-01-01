import Foundation
import Security
import Darwin

/// Both processes verify their actual running peer. The signing leaf comes
/// from each process's own signature, never from preferences or a request.
enum PairTrust {
    static let applicationID="local.padside.xiaomi6pro"
    static let helperID=applicationID+".wifi"
    static let helperName="MorkSidePad Wi-Fi"
    private static let zero=SecCSFlags(rawValue:0)
    private struct Identity {
        let id:String, executable:URL, certificate:Data
        init?(_ pid:pid_t) {
            guard pid>1 else{return nil}
            var code:SecCode?,source:SecStaticCode?
            let status:OSStatus
            if pid==getpid(){
                status=SecCodeCopySelf(PairTrust.zero,&code)
            }else{
                let guest=[kSecGuestAttributePid as String:NSNumber(value:pid)]
                status=SecCodeCopyGuestWithAttributes(nil,guest as CFDictionary,PairTrust.zero,&code)
            }
            guard status==errSecSuccess,let code,
                  SecCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSStrictValidate),nil)==errSecSuccess,
                  SecCodeCopyStaticCode(code,PairTrust.zero,&source)==errSecSuccess,let source else{return nil}
            self.init(source)
        }
        init?(_ file:URL) {
            var source:SecStaticCode?
            guard SecStaticCodeCreateWithPath(file as CFURL,PairTrust.zero,&source)==errSecSuccess,let source,
                  SecStaticCodeCheckValidity(source,SecCSFlags(rawValue:kSecCSStrictValidate),nil)==errSecSuccess else{return nil}
            self.init(source)
        }
        private init?(_ source:SecStaticCode) {
            var info:CFDictionary?
            guard SecCodeCopySigningInformation(source,SecCSFlags(rawValue:kSecCSSigningInformation),&info)==errSecSuccess,
                  let fields=info as? [String:Any],let id=fields[kSecCodeInfoIdentifier as String] as? String,
                  let executable=fields[kSecCodeInfoMainExecutable as String] as? URL,
                  let chain=fields[kSecCodeInfoCertificates as String] as? [SecCertificate],
                  let leaf=chain.first else{return nil}
            self.id=id
            self.executable=executable.standardizedFileURL
            self.certificate=SecCertificateCopyData(leaf) as Data
        }
    }
    static func trustedExecutable(_ url:URL)->Bool {
        guard let host=Identity(getpid()),let service=Identity(url),service.executable.path==url.path else{return false}
        return match(host:host,service:service)
    }
    static func linked(parent:pid_t,child:pid_t) -> Bool {
        guard parent != child,(getpid()==child ? getppid()==parent : getpid()==parent),
              let host=Identity(parent),let service=Identity(child),match(host:host,service:service) else{return false}
        return getpid() != child || getppid()==parent
    }
    private static func match(host:Identity,service:Identity)->Bool {
        guard host.id==applicationID,service.id==helperID,host.certificate==service.certificate else{return false}
        let contents=host.executable.deletingLastPathComponent().deletingLastPathComponent()
        guard contents.lastPathComponent=="Contents",contents.deletingLastPathComponent().pathExtension=="app",
              host.executable.path==contents.appendingPathComponent("MacOS/MorkSidePad").path,
              service.executable.path==contents.appendingPathComponent("Helpers/"+helperName).path,
              host.executable.resolvingSymlinksInPath().path==host.executable.path,
              service.executable.resolvingSymlinksInPath().path==service.executable.path else{return false}
        return true
    }
}

