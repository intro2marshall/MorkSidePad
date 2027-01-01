import Foundation
import Network
import Security
import CryptoKit
import Darwin
import dnssd

enum LANEvent { case verified, requestingVideo, streaming, tabletLocked, lockedForResume(Data), ended(String, recoverable: Bool) }

/// One return attempt belongs to one rendered TLS stream. Only the public
/// route ever travels as a shell argument. Both proofs stay inside sockets.
final class LANReturnTicket {
    let route:String
    private let routeBytes:Data
    private let deadline=ProcessInfo.processInfo.systemUptime+20
    private let condition=NSCondition()
    private var proofs:Data?
    private var cancelled=false,matched=false
    init(){
        var bytes=UUID().uuid
        routeBytes=withUnsafeBytes(of:&bytes){Data($0)}
        route=routeBytes.map{String(format:"%02x",$0)}.joined()
    }
    private var live:Bool {!cancelled && ProcessInfo.processInfo.systemUptime<deadline}
    func valid()->Bool {
        condition.lock();defer{condition.unlock()}
        return live
    }
    func cancel(){
        condition.lock();defer{condition.unlock()}
        cancelled=true;proofs=nil
        condition.broadcast()
    }
    func receive(_ payload:Data){
        guard LANWire.valid(LANWire.wiredProof,payload),payload.prefix(16)==routeBytes else{return}
        condition.lock();defer{condition.unlock()}
        guard live,!matched,proofs==nil else{return}
        proofs=payload.dropFirst(16)
        condition.broadcast()
    }
    /// USB can beat Wi-Fi to the Mac. Wait briefly on the USB worker only.
    func match(_ first:Data,timeout:TimeInterval=2)->Bool {
        condition.lock();defer{condition.unlock()}
        let end=min(deadline,ProcessInfo.processInfo.systemUptime+timeout)
        while live,proofs==nil {
            let remaining=end-ProcessInfo.processInfo.systemUptime
            guard remaining>0 else{break}
            _=condition.wait(until:Date(timeIntervalSinceNow:remaining))
        }
        guard live,!matched,let proofs,proofs.prefix(16)==first else{
            cancelled=true;self.proofs=nil
            return false
        }
        matched=true
        return true
    }
    func command(port:UInt16,rate:Int)->Data? {
        condition.lock();defer{condition.unlock()}
        guard live,matched,let proofs,port>1024,rate==0 || (30...144).contains(rate) else{return nil}
        self.proofs=nil
        cancelled=true
        return Data("USB1".utf8)+proofs.suffix(16)+Data([UInt8(port>>8),UInt8(truncatingIfNeeded:port),UInt8(rate)])
    }
}

final class LANReturnGate {
    private let lock=NSLock()
    private weak var current:LANReturnTicket?
    private var enabled=false,closed=false
    func activate(){lock.lock();enabled=true;lock.unlock()}
    func begin()->LANReturnTicket? {
        lock.lock();defer{lock.unlock()}
        guard enabled,!closed,current?.valid() != true else{return nil}
        let ticket=LANReturnTicket()
        current=ticket
        return ticket
    }
    func receive(_ payload:Data){
        lock.lock();defer{lock.unlock()}
        if enabled && !closed {current?.receive(payload)}
    }
    func close(){
        lock.lock();defer{lock.unlock()}
        closed=true
        current?.cancel()
        current=nil
    }
}

/// A new start supersedes any pending attempt, including events queued on the main thread.
final class LANClient {
    private let queue = DispatchQueue(label: "local.padside.lan", qos: .userInitiated)
    private let lock = NSLock()
    private var run: LANRun?
    var audio:LANAudioChannel? {lock.lock();defer{lock.unlock()};return run?.audio}
    private var latest:WirelessQuality?
    private var mirrorState=false,changingMode=false
    var switching:Bool {lock.lock();defer{lock.unlock()};return changingMode}
    func markSwitching(_ value:Bool) {lock.lock();changingMode=value;lock.unlock()}
    var mirrored:Bool {lock.lock();defer{lock.unlock()};return mirrorState}
    var quality:WirelessQuality? {lock.lock();defer{lock.unlock()};return latest}
    private var frameCount: UInt64 = 0, byteCount: UInt64 = 0
    var frames: UInt64 { lock.lock(); defer { lock.unlock() }; return frameCount }
    var bytes: UInt64 { lock.lock(); defer { lock.unlock() }; return byteCount }

    func beginWiredReturn()->LANReturnTicket? {
        lock.lock();defer{lock.unlock()}
        return changingMode ? nil:run?.returnGate.begin()
    }

    func start(peer: LANPeer, hostPort: UInt16?, highRefresh: Bool = false, recovering: Bool = false, textInput: LANTextTarget? = nil, desktop: DesktopCommand? = nil, resumeID: Data? = nil, event: @escaping (LANEvent) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let old = run
        old?.returnGate.close()
        let next = LANRun(peer, hostPort, queue, highRefresh)
        next.audio = hostPort == nil ? nil:LANAudioChannel()
        next.recovering = recovering
        next.resumeID = resumeID
        next.textInput = textInput
        mirrorState=false;changingMode=false
        if let desktop {
            next.onDesktop={ [weak self,weak next] action,port,mirror,reply in
                DispatchQueue.main.async {
                    guard let self,let next else{return}
                    self.lock.lock()
                    let current=self.run === next
                    self.lock.unlock()
                    if current {desktop(action,port,mirror,reply)}
                }
            }
        }
        next.onMirror={ [weak self,weak next] value in
            guard let self,let next else{return}
            lock.lock();defer{lock.unlock()}
            if run === next {mirrorState=value;changingMode=false}
        }
        latest=nil
        next.onQuality={ [weak self,weak next] value in
            guard let self,let next else{return}
            lock.lock();defer{lock.unlock()}
            if run === next {latest=value}
        }
        next.event = { [weak self, weak next] value, afterEvent in
            DispatchQueue.main.async { [weak self, weak next] in
                guard let self, let next else { return }
                lock.lock()
                let current = run === next
                lock.unlock()
                guard current else { return }
                event(value)
                // The coordinator may cancel or supersede this run in its callback.
                // A queued close precedes the VIDEO write in either case.
                if let afterEvent { next.queue.async { afterEvent() } }
            }
        }
        next.count = { [weak self, weak next] n in
            guard let self, let next else { return }
            lock.lock(); defer { lock.unlock() }
            guard run === next else { return }
            frameCount &+= 1
            byteCount &+= UInt64(n)
        }
        frameCount = 0; byteCount = 0
        run = next
        queue.async { old?.close(); next.start() }
    }

    func stop(afterClose:(()->Void)?=nil) {
        lock.lock(); defer { lock.unlock() }
        let old = run
        old?.returnGate.close()
        run = nil
        mirrorState=false;changingMode=false
        latest=nil
        queue.async {
            old?.close()
            if let afterClose {DispatchQueue.main.async {afterClose()}}
        }
    }

    deinit { stop() }
}

enum LANPolicy {
    static func privateIPv4(_ value: UInt32) -> Bool {
        (value >> 24 == 10) || (value >> 20 == 0xac1) || (value >> 16 == 0xc0a8)
    }

    static func allowed(_ remote: UInt32, local: UInt32, mask: UInt32) -> Bool {
        let hostMask = ~mask
        let minimum = local >> 24 == 10 ? 8 : (local >> 20 == 0xac1 ? 12 : 16)
        guard privateIPv4(remote), privateIPv4(local), local != remote,
              (minimum...30).contains(mask.nonzeroBitCount), hostMask & (hostMask &+ 1) == 0,
              (local & mask) == (remote & mask) else { return false }
        return remote & hostMask != 0 && remote & hostMask != hostMask &&
               local & hostMask != 0 && local & hostMask != hostMask
    }

    static func service(_ pin: Data) -> String {
        "padside-" + pin.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    static func resumeService(_ id:Data)->String {
        "padside-resume-" + id.map { String(format:"%02x",$0) }.joined()
    }

    static func localName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".local.") && lower.utf8.count <= 255 && lower.utf8.count > 7 &&
            !lower.contains("\\") && !lower.contains("..")
    }

    static func signature(_ challenge: Data, sign: (Data) throws -> Data) -> Data? {
        guard challenge.count == 36, challenge.starts(with: "PSW1".utf8),
              let sig = try? sign(challenge), (8...72).contains(sig.count), sig.first == 0x30 else { return nil }
        return Data([UInt8(sig.count >> 8), UInt8(sig.count & 255)]) + sig
    }

    // Network.framework may represent an IPv4 socket using a mapped IPv6
    // endpoint. Permit only the identical address, never NAT64 or a DNS name.
    static func matchesEndpoint(_ endpoint: NWEndpoint?, ip: IPv4Address, port: UInt16? = nil) -> Bool {
        guard case .hostPort(let host, let actualPort) = endpoint,
              port == nil || actualPort.rawValue == port else { return false }
        switch host {
        case .ipv4(let value): return value.rawValue == ip.rawValue
        case .ipv6(let value): return value.isIPv4Mapped && value.asIPv4?.rawValue == ip.rawValue
        case .name(let name, _): return IPv4Address(name)?.rawValue == ip.rawValue
        @unknown default: return false
        }
    }

    static func tls(_ pin: Data, _ queue: DispatchQueue) -> NWParameters {
        authenticatedTLS(queue) { _, leaf in
            LANPolicy.matches(SecCertificateCopyData(leaf) as Data, pin)
        }
    }
    static func authenticatedTLS(_ queue: DispatchQueue,
                                 verify:@escaping(SecTrust,SecCertificate)->Bool) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        sec_protocol_options_set_peer_authentication_required(options, true)
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let ref = sec_trust_copy_ref(trust).takeRetainedValue()
            guard SecTrustSetNetworkFetchAllowed(ref, false) == errSecSuccess,
                  let chain = SecTrustCopyCertificateChain(ref) as? [SecCertificate],
                  let leaf = chain.first else { complete(false); return }
            complete(verify(ref,leaf))
        }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 3
        let params = NWParameters(tls: tls, tcp: tcp)
        params.preferNoProxies = true
        return params
    }

    static func matches(_ der: Data, _ pin: Data) -> Bool {
        !der.isEmpty && pin.count == 32 && Data(SHA256.hash(data: der)) == pin
    }
}

struct LANSubnet {
    let interface: NWInterface
    let local: UInt32, mask: UInt32
    func accepts(_ ip: IPv4Address) -> Bool {
        LANPolicy.allowed(ip.rawValue.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }, local: local, mask: mask)
    }

    static func active(_ interfaces: [NWInterface]) -> [LANSubnet] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let head = first else { return [] }
        defer { freeifaddrs(head) }
        var list = [LANSubnet]()
        let required = UInt32(IFF_UP | IFF_RUNNING | IFF_BROADCAST)
        let forbidden = UInt32(IFF_LOOPBACK | IFF_POINTOPOINT)
        var cursor = first
        while let node = cursor {
            let row = node.pointee
            cursor = row.ifa_next
            guard row.ifa_flags & required == required, row.ifa_flags & forbidden == 0,
                  let addr = row.ifa_addr, addr.pointee.sa_family == AF_INET, let mask = row.ifa_netmask,
                  let namePtr = row.ifa_name else { continue }
            let name = String(cString: namePtr)
            guard name.hasPrefix("en"), Int(name.dropFirst(2)) != nil,
                  let nic = interfaces.first(where: {
                      $0.name == name && ($0.type == .wifi || $0.type == .wiredEthernet)
                  }) else { continue }
            func v4(_ ptr: UnsafeMutablePointer<sockaddr>) -> UInt32 {
                ptr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
            }
            let local = v4(addr)
            if LANPolicy.privateIPv4(local) { list.append(LANSubnet(interface: nic, local: local, mask: v4(mask))) }
        }
        return list
    }
}

// Resolve exactly one locally advertised service, never a unicast name.
// The resulting IPv4 address must be on the very link it was advertised on.
final class LANLookup {
    private let networks:[LANSubnet], queue:DispatchQueue
    private let connect:(IPv4Address,UInt16,LANSubnet)->Void
    private var closed=false
    private var queries = [DNSServiceRef]()
    private var queried = Set<Int>()

    init(networks:[LANSubnet],queue:DispatchQueue,connect:@escaping(IPv4Address,UInt16,LANSubnet)->Void){
        self.networks=networks
        self.queue=queue
        self.connect=connect
    }
    deinit {stop()}

    func stop() {
        closed=true
        queries.forEach { DNSServiceRefDeallocate($0) }
        queries.removeAll()
    }

    private func schedule(_ ref: DNSServiceRef?, _ code: DNSServiceErrorType) {
        guard code == 0, let ref else { return }
        guard DNSServiceSetDispatchQueue(ref, queue) == 0 else { DNSServiceRefDeallocate(ref); return }
        queries.append(ref)
    }

    func start(_ service:String)->Bool {
        guard !closed,queries.isEmpty else{return false}
        for index in Set(networks.map({ $0.interface.index })) {
            var ref: DNSServiceRef?
            let code = DNSServiceResolve(&ref, DNSServiceFlags(kDNSServiceFlagsForceMulticast), UInt32(index),
                                        service, "_padside._tcp", "local.", {
                _, _, nic, error, _, host, port, _, _, context in
                guard error == 0, let context, let host, let name = String(validatingUTF8: host) else { return }
                let run = Unmanaged<LANLookup>.fromOpaque(context).takeUnretainedValue()
                run.resolve(name, UInt16(bigEndian: port), Int(nic))
            }, Unmanaged.passUnretained(self).toOpaque())
            schedule(ref, code)
        }
        return !queries.isEmpty
    }

    private func resolve(_ name: String, _ port: UInt16, _ index: Int) {
        guard !closed, port > 1024, LANPolicy.localName(name),
              networks.contains(where: { $0.interface.index == index }), queried.insert(index).inserted else { return }
        var ref: DNSServiceRef?
        let code = DNSServiceGetAddrInfo(&ref, DNSServiceFlags(kDNSServiceFlagsForceMulticast), UInt32(index),
                                         DNSServiceProtocol(kDNSServiceProtocol_IPv4), name, {
            _, flags, nic, error, _, address, _, context in
            guard error == 0, flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0,
                  let context, let address, address.pointee.sa_family == AF_INET else { return }
            let run = Unmanaged<LANLookup>.fromOpaque(context).takeUnretainedValue()
            let bytes = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            guard let ip = IPv4Address(withUnsafeBytes(of: bytes, { Data($0) })) else { return }
            run.found(ip, Int(nic))
        }, Unmanaged.passUnretained(self).toOpaque())
        discoveredPort[index] = port
        schedule(ref, code)
    }

    private var discoveredPort = [Int: UInt16]()
    private func found(_ ip: IPv4Address, _ index: Int) {
        guard !closed, let port = discoveredPort[index],
              let net = networks.first(where: { $0.interface.index == index && $0.accepts(ip) }) else { return }
        stop()
        connect(ip, port, net)
    }

}

// The entire run, including DNS-SD registration and teardown, is confined to queue.
// Never browse all instances, pass peer-supplied names to unicast DNS, or connect by name.
private final class LANRun {
    let returnGate=LANReturnGate()
    private static let signerQueue=DispatchQueue(label:"local.padside.wifi.sign",qos:.userInitiated)
    let peer: LANPeer, hostPort: UInt16?, queue: DispatchQueue
    let highRefresh: Bool
    var event: ((LANEvent, (() -> Void)?) -> Void)?
    var count: ((Int) -> Void)?
    var recovering = false
    var resumeID:Data?
    var textInput: LANTextTarget?
    var onQuality:((WirelessQuality)->Void)?
    var onDesktop:DesktopCommand?
    var onMirror:((Bool)->Void)?
    private var monitor: NWPathMonitor?
    private var networks = [LANSubnet]()
    private var lookup:LANLookup?
    private var timer: DispatchWorkItem?
    private var pad: NWConnection?
    private var bridge: LANBridge?
    var audio:LANAudioChannel?
    private var closed = false, discovering = false, authenticated = false, streaming = false

    init(_ peer: LANPeer, _ hostPort: UInt16?, _ queue: DispatchQueue, _ highRefresh:Bool=false) {
        self.highRefresh = highRefresh
        self.peer = peer; self.hostPort = hostPort; self.queue = queue
    }

    func start() {
        if let resumeID,hostPort==nil || !LANWire.valid(LANWire.resumeNotice,resumeID) {
            return fail("恢复请求无效",recoverable:false)
        }
        guard peer.fingerprint.count == 32, peer.fingerprint.contains(where: { $0 != 0 }),
              peer.service == LANPolicy.service(peer.fingerprint),
              hostPort.map({ $0 > 1024 }) ?? true else { return fail("请重新配对平板", recoverable:false) }
        let paths = NWPathMonitor()
        monitor = paths
        timeout(3, "请连接同一局域网")
        paths.pathUpdateHandler = { [weak self] path in
            guard let self, !closed, monitor != nil else { return }
            monitor?.cancel()
            monitor = nil
            networks = LANSubnet.active(path.availableInterfaces)
            guard !networks.isEmpty else { return fail("请连接同一局域网") }
            // After unlock even the tablet's IP or listener port may have
            // changed. Resolve only the service advertised for this lock.
            if resumeID != nil {return discover()}
            if peer.port > 1024, let raw = IPv4Address(peer.address), let ip = IPv4Address(raw.rawValue),
               let subnet = networks.first(where: { $0.accepts(ip) }) {
                connect(ip, peer.port, subnet)
            } else { discover() }
        }
        paths.start(queue: queue)
    }

    private func timeout(_ delay: Double, _ text: String, retry: Bool = false, recoverable:Bool = true) {
        timer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            if retry { self?.fallback(text) } else { self?.fail(text,recoverable:recoverable) }
        }
        timer = work
        queue.asyncAfter(deadline: .now()+delay, execute: work)
    }

    private func discover() {
        discovering = true
        timeout(recovering ? 1.45 : 4, "找不到已配对的平板，请检查局域网和权限")
        let resolver=LANLookup(networks:networks,queue:queue){ [weak self] ip,port,net in
            guard let self,!closed,pad==nil else{return}
            lookup=nil
            connect(ip,port,net)
        }
        lookup=resolver
        if !resolver.start(resumeID.map(LANPolicy.resumeService) ?? peer.service) {
            fail("无法通过局域网查找平板")
        }
    }

    private func disconnect() {
        pad?.stateUpdateHandler = nil
        pad?.pathUpdateHandler = nil
        pad?.forceCancel()
        pad = nil
    }

    private func fallback(_ text: String) {
        guard !closed else { return }
        guard !discovering, !authenticated else { return fail(text) }
        disconnect()
        discover()
    }

    private func connect(_ ip: IPv4Address, _ port: UInt16, _ net: LANSubnet) {
        let source = withUnsafeBytes(of: net.local.bigEndian) { IPv4Address(Data($0)) }
        guard let source else { return fail("无法绑定局域网接口") }
        let params = LANPolicy.tls(peer.fingerprint, queue)
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(source), port: .any)
        params.requiredInterface = net.interface
        params.prohibitedInterfaceTypes = [.loopback, .cellular, .other]
        let connection = NWConnection(host: .ipv4(ip), port: NWEndpoint.Port(rawValue: port)!, using: params)
        pad = connection
        // The first local-network prompt can outlive a normal TCP deadline.
        // Keep the existing USB session usable while the person decides.
        timeout(recovering || resumeID != nil ? 2.8 : 24, "平板未响应，请检查无线连接", retry: true)

        let destination = connection.endpoint
        func permitted(_ path: NWPath?) -> Bool {
            guard let path, path.status == .satisfied, path.usesInterfaceType(net.interface.type),
                  LANPolicy.matchesEndpoint(destination, ip: ip, port: port) else { return false }
            // Some path updates omit endpoint metadata. Both socket endpoints
            // are fixed numerically at construction, as is the physical interface.
            if let local = path.localEndpoint, !LANPolicy.matchesEndpoint(local, ip: source) { return false }
            if let remote = path.remoteEndpoint, !LANPolicy.matchesEndpoint(remote, ip: ip, port: port) { return false }
            return LANSubnet.active([net.interface]).contains { $0.local == net.local && $0.accepts(ip) }
        }
        connection.pathUpdateHandler = { [weak self, weak connection] path in
            guard let self, let connection, pad === connection, !closed, authenticated else { return }
            if !permitted(path) { fail("局域网连接已改变") }
        }
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, pad === connection, !closed else { return }
            switch state {
            case .ready:
                guard permitted(connection.currentPath) else { return fallback("请使用同一局域网") }
                authenticated = true
                timeout(5, "平板验证超时")
                handshake()
            case .waiting:
                if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
                    if recovering || resumeID != nil { fail("请在系统设置中允许 MorkSidePad 访问本地网络",recoverable:false) }
                    else { timeout(45,"请在系统设置的「隐私与安全性 → 本地网络」允许 MorkSidePad，然后重试",recoverable:false) }
                }else{fallback("无线连接失败，请检查平板或重新配对")}
            case .failed, .cancelled: fallback("无线连接失败，请检查平板或重新配对")
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func read(_ count: Int, _ then: @escaping (Data) -> Void) {
        pad?.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            guard let self, !closed else { return }
            guard error == nil, let data, data.count == count else { return fail("平板验证连接已断开") }
            then(data)
        }
    }

    private func send(_ bytes: Data, then: @escaping () -> Void) {
        pad?.send(content: bytes, completion: .contentProcessed { [weak self] error in
            guard let self, !closed else { return }
            if error != nil { fail("平板验证连接已断开") } else { then() }
        })
    }

    private func handshake() {
        read(36) { [weak self] challenge in
            guard let self else { return }
            guard challenge.starts(with: "PSW1".utf8) else { return fail("平板验证消息异常",recoverable:false) }
            if let hint = peer.clientHint, hint.count == 32 {
                send(Data([0,0]) + hint) { [weak self] in self?.sign(challenge) }
            } else {
                sign(challenge)
            }
        }
    }

    // Keychain may present an authorization dialog. Keep the I/O queue free
    // so cancelling, closing or replacing the session always takes effect.
    private func sign(_ challenge: Data) {
        timeout(300, "等待钥匙串授权超时，请重新连接",recoverable:false)
        Self.signerQueue.async { [weak self, peer, queue] in
            // A cancelled or replaced connection must not start a queued
            // keychain request after the previous one finishes.
            guard queue.sync(execute:{self?.closed == false}) else{return}
            let response = LANPolicy.signature(challenge) { data in
                try peer.sign(data) { queue.sync { self?.closed == false } }
            }
            queue.async { [weak self] in
                guard let self, !closed else { return }
                guard let response else { return fail("未能使用本机的配对密钥，请检查钥匙串授权",recoverable:false) }
                timeout(5, "平板验证超时")
                send(response) { [weak self] in self?.read(4) { [weak self] ok in
                    guard let self else { return }
                    guard ok.elementsEqual("OK01".utf8) else { return fail("平板未接受配对",recoverable:false) }
                    if hostPort == nil { request(0x50) }
                    else { event?(.requestingVideo, { [weak self] in guard let self else { return }; self.request(self.highRefresh ? 0x57 : 0x56) }) }
                }}
            }
        }
    }

    private func request(_ byte: UInt8) {
        guard !closed else { return }
        // The public discovery record is only a hint. The authenticated
        // tablet must accept this exact pending lock before video can start.
        let command = Data([resumeID == nil ? byte : (highRefresh ? 0x59:0x58)])
        let request=command+(resumeID ?? Data())
        send(request) { [weak self] in self?.read(1) { [weak self] reply in
            guard let self else { return }
            guard reply == command else { return fail("平板未接受无线请求") }
            ready()
        }}
    }

    private func ready() {
        timer?.cancel(); timer = nil
        guard let hostPort, let pad else { event?(.verified, nil); close(); return }
        let link = LANBridge(pad: pad, port: hostPort, queue: queue, highRefresh: highRefresh, textInput: textInput, sent: { [weak self] size in
            guard let self, !closed else { return }
            count?(size)
        }, rendered: { [weak self] in
            guard let self, !closed, !streaming else { return }
            streaming = true
            event?(.streaming, nil)
        }, failure: { [weak self] reason in self?.fail(reason) })
        bridge = link
        link.onWiredReady={ [weak self] in self?.returnGate.activate() }
        link.onWiredProof={ [weak self] payload in self?.returnGate.receive(payload) }
        link.onTabletLocked={ [weak self] id in
            guard let self,!closed,streaming else{return}
            event?(id.map(LANEvent.lockedForResume) ?? .tabletLocked,nil)
            close()
        }
        link.audio=audio
        link.onQuality=onQuality
        link.onDesktop=onDesktop;link.onMirror=onMirror
        link.start()
    }

    private func fail(_ reason: String, recoverable:Bool = true) {
        guard !closed else { return }
        event?(.ended(reason, recoverable:recoverable), nil)
        close()
    }

    func close() {
        guard !closed else { return }
        closed = true
        returnGate.close()
        timer?.cancel(); timer = nil
        monitor?.cancel(); monitor = nil
        lookup?.stop();lookup=nil
        bridge?.stop(); bridge = nil
        audio?.close()
        disconnect()
        count = nil; event = nil
    }
}
