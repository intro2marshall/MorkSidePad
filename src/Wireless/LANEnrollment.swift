import Foundation
import CryptoKit
import Network
import Security
import IOKit

struct WirelessPairDisplay:Equatable {
    enum Step:String {case idle,searching,connecting,compare,waiting,done,failed}
    var step:Step = .idle
    var detail=""
    var name=""
    var code=""
    var offers:[String]=[]
    var inProgress:Bool { [.searching,.connecting,.compare,.waiting].contains(step) }
    func matchesConfirmation(_ proposed:String)->Bool {
        step == .compare && !proposed.isEmpty && proposed==code
    }
    var snapshot:[String:Any] {
        ["pairStep":step.rawValue,"pairDetail":detail,"pairName":name,"pairCode":code,
         "pairDevices":offers.map{["id":$0,"name":LANEnrollment.label($0)]}]
    }
}

/// A pairing socket is deliberately separate from the pinned video client.
/// It can only exchange public identity material and a one-time signed proof.
/// Playback always opens a fresh connection with the exact approved pin.
final class LANEnrollment {
    private static let signing=DispatchQueue(label:"local.padside.enrollment.sign",qos:.userInitiated)
    private let active:()->Bool
    private let change:(WirelessPairDisplay)->Void
    private let finish:(LANPeer?,String)->Void
    private var state=WirelessPairDisplay()
    private var browser:NWBrowser?
    private var paths:NWPathMonitor?
    private var resolver:LANLookup?
    private var socket:NWConnection?
    private var clock:DispatchSourceTimer?
    private var deadline:DispatchTime = .distantFuture
    private var closed=false, approved=false, sentProof=false
    private var canContinue:Bool {!closed && DispatchTime.now()<deadline && active()}
    private var fingerprint=Data(), evidence=Data()
    private var destination:String="", port:UInt16=0

    init(active:@escaping()->Bool,change:@escaping(WirelessPairDisplay)->Void,
         finish:@escaping(LANPeer?,String)->Void){
        self.active=active
        self.change=change
        self.finish=finish
    }

    // Read the public product family only. Never send a user-chosen host name,
    // computer serial number, hardware identifier, or local account name.
    private static let families=["Mac","MacBook Air","MacBook Pro","Mac mini","Mac Studio","Mac Pro","iMac","MacBook"]
    static let computerFamily:UInt8={
        let node=IORegistryEntryFromPath(kIOMainPortDefault,"IODeviceTree:/product")
        guard node != 0 else{return 0}
        defer{IOObjectRelease(node)}
        guard let bytes=IORegistryEntryCreateCFProperty(node,"product-name" as CFString,nil,0)?.takeRetainedValue() as? Data,
              let text=String(data:bytes.prefix(64),encoding:.utf8),
              let index=families.indices.dropFirst().first(where:{text.hasPrefix(families[$0])}) else{return 0}
        return UInt8(index)
    }()
    static var computerLabel:String { families[Int(computerFamily)] }

    static func accepted(_ name:String)->Bool {
        name.utf8.count==15 && name.hasPrefix("morkpair-") &&
            name.suffix(6).utf8.allSatisfy{(48...57).contains($0)} &&
            name.suffix(6).first != "0"
    }
    static func label(_ name:String)->String { "MorkSidePad · "+name.suffix(6) }
    static func address(_ input:String)->(IPv4Address,UInt16)? {
        guard input.utf8.count<=21 else{return nil}
        let parts=input.split(separator:":",omittingEmptySubsequences:false)
        guard parts.count==2,let port=UInt16(parts[1]),port>1024,String(port)==parts[1],
              let ip=IPv4Address(String(parts[0])),
              ip.rawValue.map(String.init).joined(separator:".")==parts[0],
              LANPolicy.privateIPv4(ip.rawValue.reduce(UInt32(0)){$0 << 8 | UInt32($1)}) else{return nil}
        return (ip,port)
    }
    static func comparison(_ evidence:Data)->String {
        let bytes=Array(SHA256.hash(data:evidence).prefix(8))
        return stride(from:0,to:8,by:2).map{String(format:"%02X%02X",bytes[$0],bytes[$0+1])}
            .joined(separator:" ")
    }
    static func transcript(_ nonce:Data,_ pin:Data,_ point:Data)->Data? {
        guard nonce.count==36,nonce.starts(with:"MSP1".utf8),pin.count==32,point.count==65,
              (try? P256.Signing.PublicKey(x963Representation:point)) != nil else{return nil}
        return nonce+pin+point
    }

    func start(){
        guard !closed,clock==nil,active() else{return fail("请先解锁 Mac，并断开当前副屏。")}
        deadline = .now()+120
        let timer=DispatchSource.makeTimerSource(queue:.main)
        timer.schedule(deadline:.now()+0.5,repeating:0.5)
        timer.setEventHandler{[weak self] in
            guard let self,!closed else{return}
            if !active(){fail("设备状态已改变，配对已取消。")}
            else if DispatchTime.now()>=deadline{fail("配对已超时，请在平板上重新点「添加电脑」。")}
        }
        clock=timer;timer.resume()
        state.step = .searching
        state.detail="请在同一局域网的平板上打开「添加电脑」，再选择对应的平板。"
        change(state)
        let options=NWParameters.tcp
        options.prohibitedInterfaceTypes=[.loopback,.cellular,.other]
        options.preferNoProxies=true
        options.includePeerToPeer=false
        let query=NWBrowser(for:.bonjour(type:"_padside._tcp",domain:"local."),using:options)
        browser=query
        query.browseResultsChangedHandler={ [weak self,weak query] results,_ in
            guard let self,!closed,let query,browser===query else{return}
            let names=Set(results.compactMap { row -> String? in
                guard case .service(let name,let type,let domain,_)=row.endpoint,
                      ["_padside._tcp","_padside._tcp."].contains(type),["local","local."].contains(domain),
                      Self.accepted(name) else{return nil}
                return name
            })
            state.offers=Array(names.sorted().prefix(24))
            change(state)
        }
        query.stateUpdateHandler={ [weak self,weak query] event in
            guard let self,!closed,let query,browser===query else{return}
            switch event {
            case .failed,.waiting:
                state.detail="未发现平板。请允许访问本地网络，或输入平板显示的局域网地址。"
                change(state)
            default:break
            }
        }
        query.start(queue:.main)
    }

    func select(_ value:String){
        guard !closed,state.step == .searching else{return}
        guard active() else{return fail("配对已取消。")}
        let offered=state.offers.contains(value) && Self.accepted(value)
        let manual=Self.address(value)
        guard offered || manual != nil else{
            state.detail="请选择列表中的平板，或按照平板显示的格式输入局域网地址和端口。"
            change(state);return
        }
        browser?.cancel();browser=nil
        state=WirelessPairDisplay(step:.connecting,detail:"正在建立加密连接…",
                                  name:offered ? Self.label(value):"MorkSidePad")
        change(state)
        let monitor=NWPathMonitor()
        paths=monitor
        monitor.pathUpdateHandler={ [weak self,weak monitor] path in
            guard let self,!closed,let monitor,paths===monitor else{return}
            monitor.cancel();paths=nil
            let links=LANSubnet.active(path.availableInterfaces)
            guard !links.isEmpty else{return fail("请连接与平板相同的局域网。")}
            if let (ip,port)=manual {
                guard let subnet=links.first(where:{$0.accepts(ip)}) else{return fail("该地址不在当前局域网中。")}
                connect(ip,port,subnet)
            }else{
                let lookup=LANLookup(networks:links,queue:.main){ [weak self] ip,port,net in
                    guard let self,!closed else{return}
                    resolver=nil
                    connect(ip,port,net)
                }
                resolver=lookup
                if !lookup.start(value){fail("未能解析平板地址，请改用手动地址。")}
            }
        }
        monitor.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+8){ [weak self] in
            guard let self,!closed,socket==nil else{return}
            fail("找不到这台平板，请重新搜索或手动输入地址。")
        }
    }

    // A first-time connection has no CA-issued tablet certificate. Require
    // Android's P-256 certificate, bind its full hash to the displayed
    // comparison, and never override an existing pin automatically.
    private func inspect(_ trust:SecTrust,_ certificate:SecCertificate)->Bool {
        guard !closed,active(),fingerprint.isEmpty,
              SecTrustSetPolicies(trust,SecPolicyCreateBasicX509())==errSecSuccess,
              SecTrustSetAnchorCertificates(trust,[certificate] as CFArray)==errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust,true)==errSecSuccess,
              SecTrustEvaluateWithError(trust,nil),
              let key=SecCertificateCopyKey(certificate),
              let attrs=SecKeyCopyAttributes(key) as? [String:Any],
              attrs[kSecAttrKeyType as String] as? String == kSecAttrKeyTypeECSECPrimeRandom as String,
              attrs[kSecAttrKeySizeInBits as String] as? Int == 256 else{return false}
        fingerprint=Data(SHA256.hash(data:SecCertificateCopyData(certificate) as Data))
        return LANPeer.saved.map{$0.fingerprint==fingerprint} ?? true
    }

    private func connect(_ ip:IPv4Address,_ number:UInt16,_ network:LANSubnet) {
        guard !closed,active(),socket==nil,network.accepts(ip),
              let source=withUnsafeBytes(of:network.local.bigEndian,{IPv4Address(Data($0))}),
              let remotePort=NWEndpoint.Port(rawValue:number),number>1024 else{return fail("无效的局域网地址。")}
        let options=LANPolicy.authenticatedTLS(.main){ [weak self] trust,leaf in
            self?.inspect(trust,leaf) ?? false
        }
        options.requiredLocalEndpoint = .hostPort(host:.ipv4(source),port:.any)
        options.requiredInterface=network.interface
        options.prohibitedInterfaceTypes=[.loopback,.cellular,.other]
        let link=NWConnection(host:.ipv4(ip),port:remotePort,using:options)
        func sameRoute(_ path:NWPath?)->Bool {
            guard let path,path.status == .satisfied,path.usesInterfaceType(network.interface.type),
                  LANSubnet.active([network.interface]).contains(where:{$0.local==network.local && $0.accepts(ip)})
                else{return false}
            if let local=path.localEndpoint,!LANPolicy.matchesEndpoint(local,ip:source){return false}
            if let remote=path.remoteEndpoint,!LANPolicy.matchesEndpoint(remote,ip:ip,port:number){return false}
            return true
        }
        socket=link
        destination=ip.rawValue.map(String.init).joined(separator:".")
        port=number
        link.pathUpdateHandler={ [weak self,weak link] path in
            guard let self,!closed,let link,socket===link,case .ready=link.state else{return}
            if !sameRoute(path){fail("网络已切换，请重新配对。")}
        }
        link.stateUpdateHandler={ [weak self,weak link] status in
            guard let self,!closed,let link,socket===link else{return}
            switch status {
            case .ready:
                guard sameRoute(link.currentPath),fingerprint.count==32 else{return fail("请在同一局域网内配对。")}
                beginProof()
            case .waiting:
                if link.currentPath?.unsatisfiedReason == .localNetworkDenied {
                    fail("请在系统设置中允许 MorkSidePad 访问本地网络。")
                }else{fail("连接不上平板，请在平板保持配对页打开。")}
            case .failed,.cancelled:
                if let old=LANPeer.saved,!fingerprint.isEmpty,old.fingerprint != fingerprint {
                    fail(PairError.mismatched.message)
                }else{fail("平板未接受本次配对，原有配对未改变。")}
            default:break
            }
        }
        link.start(queue:.main)
    }

    private func send(_ bytes:Data,_ next:@escaping()->Void) {
        socket?.send(content:bytes,completion:.contentProcessed{ [weak self] error in
            guard let self,!closed else{return}
            guard error==nil,active() else{return fail("配对连接已断开。")}
            next()
        })
    }
    private func receive(_ n:Int,_ next:@escaping(Data)->Void) {
        socket?.receive(minimumIncompleteLength:n,maximumLength:n){ [weak self] data,_,_,error in
            guard let self,!closed else{return}
            guard error==nil,let data,data.count==n,canContinue else{return fail("平板已取消或配对连接已断开。")}
            next(data)
        }
    }
    private func beginProof(){
        receive(36){ [weak self] nonce in
            guard let self,nonce.starts(with:"MSP1".utf8) else{self?.fail("请先在平板点「添加电脑」。");return}
            Self.signing.async { [weak self] in
                guard DispatchQueue.main.sync(execute:{self?.canContinue==true}) else{return}
                let point=try? PairIdentity.publicPoint {DispatchQueue.main.sync {self?.canContinue==true}}
                DispatchQueue.main.async{ [weak self] in
                    guard let self,!closed,active() else{return}
                    guard let point,let proof=Self.transcript(nonce,fingerprint,point) else{return fail(PairError.localKey.message)}
                    evidence=proof
                    send(Data("MSE1".utf8)+point){ [weak self] in self?.readyForComparison() }
                }
            }
        }
    }
    private func readyForComparison(){
        receive(4){ [weak self] marker in
            guard let self,marker.elementsEqual("CMP1".utf8) else{self?.fail("无效的配对请求。");return}
            state.step = .compare
            state.code=Self.comparison(evidence)
            state.detail="请核对平板与 Mac 上的四组字符。全部一致时，在两端分别确认。"
            change(state)
            receive(4){ [weak self] response in
                guard let self,approved,sentProof,response.elementsEqual("ACK1".utf8)
                    else{self?.fail("未收到双方确认，配对已停止。");return}
                send(Data("SYN1".utf8)+Data([Self.computerFamily])){ [weak self] in self?.receipt() }
            }
        }
    }

    func confirm(){
        guard canContinue,!approved,state.step == .compare,!state.code.isEmpty else{return}
        approved=true
        state.step = .waiting
        state.detail="请在平板上核对并确认配对。"
        change(state)
        Self.signing.async{ [weak self, evidence] in
            guard DispatchQueue.main.sync(execute:{self?.canContinue==true}) else{return}
            let signed=try? PairIdentity.approveEnrollment(evidence) {DispatchQueue.main.sync {self?.canContinue==true}}
            DispatchQueue.main.async{ [weak self] in
                guard let self,!closed,active() else{return}
                guard let signed,(8...72).contains(signed.count) else{return fail(PairError.localKey.message)}
                sentProof=true
                send(Data("MOK1".utf8)+Data([0,UInt8(signed.count)])+signed){}
            }
        }
    }
    private func receipt(){
        receive(43){ [weak self] data in
            guard let self,var peer=try? LANPeer.unpack(Array(data.prefix(42))),peer.fingerprint==fingerprint,
                  peer.address==destination,peer.port==port,evidence.count==133,
                  let count=data.last,(1...64).contains(count)
                else{self?.fail("平板配对回执无效。");return}
            peer.clientHint=Data(SHA256.hash(data:evidence.suffix(65)))
            receive(Int(count)){ [weak self] name in
                guard let self else{return}
                peer.deviceName=LANPeer.displayName(String(data:name,encoding:.utf8))
                cancel()
                finish(peer,"已验证两台设备。")
            }
        }
    }
    private func fail(_ reason:String){
        guard !closed else{return}
        cancel()
        finish(nil,reason)
    }
    func cancel(){
        guard !closed else{return}
        closed=true
        clock?.cancel();clock=nil
        browser?.cancel();browser=nil
        paths?.cancel();paths=nil
        resolver?.stop();resolver=nil
        socket?.stateUpdateHandler=nil;socket?.pathUpdateHandler=nil
        socket?.forceCancel();socket=nil
        evidence.removeAll()
        state=WirelessPairDisplay()
    }
    deinit{cancel()}
}
