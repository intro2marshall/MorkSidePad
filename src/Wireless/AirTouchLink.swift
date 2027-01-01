import Foundation
import Network
import Darwin

// A UDP invitation carries no identity or commands. Only return to the
// numeric sender on the receiving LAN, with the paired tablet's TLS pin.
private struct AirTouchRoute {
    let nic:NWInterface, local:NWEndpoint.Host, remote:NWEndpoint.Host

    static func invitation(_ data:Data)->NWEndpoint.Port? {
        guard data.count==6,data.starts(with:"PSA1".utf8) else{return nil}
        let port=data.suffix(2).reduce(UInt16(0)){$0 << 8 | UInt16($1)}
        return port>1024 ? NWEndpoint.Port(rawValue:port):nil
    }

    private static func ip(_ endpoint:NWEndpoint?)->IPAddress? {
        guard case .hostPort(let host,_) = endpoint else{return nil}
        switch host {
        case .ipv4(let address):return address
        case .ipv6(let address):return address.isIPv4Mapped ? address.asIPv4:address
        default:return nil
        }
    }

    static func sameLAN(_ local:Data,_ remote:Data,_ mask:Data)->Bool {
        guard local.count==remote.count,mask.count==local.count,remote != local else{return false}
        if local.count==4 {
            func raw(_ data:Data)->UInt32 {data.reduce(0){$0 << 8 | UInt32($1)}}
            return LANPolicy.allowed(raw(remote),local:raw(local),mask:raw(mask))
        }
        guard let v6=IPv6Address(remote),v6.isLinkLocal || v6.isUniqueLocal || remote[remote.startIndex] & 0xe0 == 0x20,
              local.prefix(8)==remote.prefix(8) else{return false}
        return zip(zip(local,remote),mask).allSatisfy { ($0.0.0 ^ $0.0.1) & $0.1 == 0 }
    }

    static func from(_ socket:NWConnection)->Self? {
        guard let path=socket.currentPath,path.status == .satisfied,
              let src=ip(socket.endpoint),let dst=ip(path.localEndpoint),
              !src.isLoopback,!src.isMulticast,src.rawValue.count==dst.rawValue.count else{return nil}
        var list:UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list)==0,let head=list else{return nil}
        defer{freeifaddrs(head)}
        let online=UInt32(IFF_UP | IFF_RUNNING)
        var next=list
        while let node=next {
            let p=node.pointee
            next=p.ifa_next
            guard p.ifa_flags & online == online, p.ifa_flags & UInt32(IFF_LOOPBACK|IFF_POINTOPOINT)==0,
                  let addr=p.ifa_addr,let mask=p.ifa_netmask,let name=p.ifa_name,
                  let nic=path.availableInterfaces.first(where:{
                      $0.name==String(cString:name) && $0.name.hasPrefix("en") &&
                      ($0.type == .wifi || $0.type == .wiredEthernet) && path.usesInterfaceType($0.type)
                  }),src.interface?.index ?? nic.index == nic.index,dst.interface?.index ?? nic.index == nic.index
            else{continue}
            if addr.pointee.sa_family==AF_INET,let from=src as? IPv4Address,let to=dst as? IPv4Address {
                func raw(_ sa:UnsafeMutablePointer<sockaddr>)->Data {
                    sa.withMemoryRebound(to:sockaddr_in.self,capacity:1){
                        withUnsafeBytes(of:$0.pointee.sin_addr){Data($0)}
                    }
                }
                guard raw(addr)==to.rawValue,sameLAN(to.rawValue,from.rawValue,raw(mask)) else{continue}
                return Self(nic:nic,local:.ipv4(to),remote:.ipv4(from))
            }
            if addr.pointee.sa_family==AF_INET6,let from=src as? IPv6Address,let to=dst as? IPv6Address {
                func raw(_ sa:UnsafeMutablePointer<sockaddr>)->Data {
                    sa.withMemoryRebound(to:sockaddr_in6.self,capacity:1){
                        withUnsafeBytes(of:$0.pointee.sin6_addr){Data($0)}
                    }
                }
                var address=raw(addr)
                // Darwin can embed the link-local scope index in the second word.
                if to.isLinkLocal {address[2]=0;address[3]=0}
                guard address==to.rawValue,sameLAN(address,from.rawValue,raw(mask)),
                      let local=IPv6Address(address,nic),let remote=IPv6Address(from.rawValue,nic) else{continue}
                return Self(nic:nic,local:.ipv6(local),remote:.ipv6(remote))
            }
        }
        return nil
    }
}

// All callbacks and state changes run on the main queue, except the system
// keychain operation. This listener lives only for the current AirPlay display.
final class AirTouchLink {
    private let peer:LANPeer
    private let onRequest:(AirTouchRequest)->Void, onFailure:(String)->Void
    private var listener:NWListener?
    var hasListener:Bool {listener != nil}
    private var request:AirTouchRequest?
    private var invitation:NWConnection?
    private var nextAttempt:DispatchTime = .now()

    init(peer:LANPeer,onRequest:@escaping (AirTouchRequest)->Void,onFailure:@escaping (String)->Void){
        self.peer=peer;self.onRequest=onRequest;self.onFailure=onFailure
    }
    func start(){
        guard listener==nil,peer.valid else{return}
        let options=NWParameters.udp
        options.prohibitedInterfaceTypes=[.cellular,.loopback,.other]
        guard let source=try? NWListener(using:options,on:47847) else{return onFailure("无法启动 AirPlay 触控连接。")}
        listener=source
        source.stateUpdateHandler={ [weak self,weak source] state in
            guard let self,let source,listener === source else{return}
            if case .failed=state {
                stop()
                onFailure("AirPlay 触控连接不可用，请检查本地网络权限。")
            }
        }
        source.newConnectionHandler={ [weak self,weak source] socket in
            guard let self,let source,listener === source,invitation==nil,request==nil,
                  DispatchTime.now()>=nextAttempt else{return socket.cancel()}
            invitation=socket
            socket.start(queue:.main)
            socket.receiveMessage{ [weak self,weak socket] data,_,complete,error in
                guard let self,let socket,invitation===socket else{return}
                invitation=nil
                defer{socket.cancel()}
                guard complete,error==nil,let data,let port=AirTouchRoute.invitation(data),
                      let route=AirTouchRoute.from(socket),request==nil else{return}
                nextAttempt = .now()+0.8
                connect(route,port)
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+1){ [weak self,weak socket] in
                guard let self,let socket,invitation===socket else{return}
                invitation=nil
                socket.cancel()
            }
        }
        source.start(queue:.main)
    }
    private func connect(_ route:AirTouchRoute,_ port:NWEndpoint.Port){
        let options=LANPolicy.tls(peer.fingerprint,.main)
        options.requiredLocalEndpoint = .hostPort(host:route.local,port:.any)
        options.requiredInterface=route.nic
        options.prohibitedInterfaceTypes=[.cellular,.loopback,.other]
        let socket=NWConnection(host:route.remote,port:port,using:options)
        let session=AirTouchRequest(socket:socket,peer:peer,onRequest:onRequest){ [weak self] message in
            self?.request=nil
            if let message {self?.onFailure(message)}
        }
        request=session
        session.start()
    }
    func stop(){
        listener?.cancel();listener=nil
        invitation?.cancel();invitation=nil
        request?.close()
    }
    deinit{stop()}
}

final class AirTouchRequest {
    private static let signer=DispatchQueue(label:"local.padside.airtouch.sign",qos:.userInitiated)
    private let socket:NWConnection, peer:LANPeer
    private let onRequest:(AirTouchRequest)->Void,onClose:(String?)->Void
    private var timer:DispatchWorkItem?
    private var accepted=false,armed=false,finishing=false
    fileprivate private(set) var closed=false
    var cancelled:Bool {closed || finishing}

    fileprivate init(socket:NWConnection,peer:LANPeer,onRequest:@escaping (AirTouchRequest)->Void,
                     onClose:@escaping (String?)->Void){
        self.socket=socket;self.peer=peer;self.onRequest=onRequest;self.onClose=onClose
    }
    fileprivate func start(){
        deadline(4)
        socket.stateUpdateHandler={ [weak self] state in
            guard let self,!closed else{return}
            switch state {
            case .ready:
                deadline(15)
                read(36){ [weak self] challenge in self?.sign(challenge) }
            case .failed,.waiting,.cancelled:close()
            default:break
            }
        }
        socket.start(queue:.main)
    }
    private func deadline(_ seconds:Double){
        timer?.cancel()
        let work=DispatchWorkItem{ [weak self] in self?.close() }
        timer=work
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds,execute:work)
    }
    private func read(_ count:Int,then:@escaping (Data)->Void){
        socket.receive(minimumIncompleteLength:count,maximumLength:count){ [weak self] data,_,end,error in
            guard let self,!cancelled else{return}
            guard !end,error==nil,let data,data.count==count else{return close()}
            then(data)
        }
    }
    private func send(_ data:Data,then:@escaping ()->Void){
        socket.send(content:data,completion:.contentProcessed{ [weak self] error in
            guard let self,!closed else{return}
            if error != nil{close()}else{then()}
        })
    }
    private func sign(_ challenge:Data){
        guard challenge.starts(with:"PSA1".utf8) else{return close()}
        Self.signer.async{ [weak self,peer] in
            guard DispatchQueue.main.sync(execute:{self?.cancelled==false}) else{return}
            let signature=try? peer.signAirTouch(challenge) {
                DispatchQueue.main.sync {self?.cancelled==false}
            }
            DispatchQueue.main.async{ [weak self] in
                guard let self,!cancelled else{return}
                guard let signature,(8...72).contains(signature.count),signature.first==0x30
                else{return close("请检查 Mac 上 MorkSidePad 的钥匙串授权。")}
                deadline(4)
                send(Data([0,UInt8(signature.count)]) + signature){ [weak self] in
                    self?.read(4){ [weak self] ack in
                        guard let self else{return}
                        guard ack.elementsEqual("OKA1".utf8) else{return close()}
                        accepted=true
                        deadline(24)
                        // No more application bytes are expected. EOF also
                        // revokes a pending Bluetooth association immediately.
                        read(1){ [weak self] _ in self?.close() }
                        onRequest(self)
                    }
                }
            }
        }
    }
    func arm(_ host:Data){
        guard accepted,!armed,!cancelled else{return}
        guard host.count==32,host.contains(where:{$0 != 0}) else{return finish(false)}
        armed=true
        send(Data("ARMA".utf8)+host){}
    }
    func finish(_ success:Bool){
        guard accepted,!cancelled else{return}
        finishing=true
        deadline(2)
        let result=success && armed ? "LINK":"FAIL"
        socket.send(content:Data(result.utf8),contentContext:.finalMessage,isComplete:true,
                    completion:.contentProcessed{ [weak self] _ in self?.close() })
    }
    fileprivate func close(_ message:String?=nil){
        guard !closed else{return}
        closed=true
        timer?.cancel();timer=nil
        socket.stateUpdateHandler=nil
        socket.cancel()
        onClose(message)
    }
}
