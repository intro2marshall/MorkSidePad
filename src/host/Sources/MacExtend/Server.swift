import Darwin
import Foundation

protocol ServerDelegate: AnyObject {
    func clientConnected(_ connection: UInt64)
    func received(_ message: Incoming)
    func clientDisconnected()
}

/// TCP server on 127.0.0.1 (reached from the phone through `adb reverse`). One client at a time.
/// The reader thread owns the client socket; writes go through one serial queue with a frame cap.
final class Server {
    weak var delegate: ServerDelegate?
    private let port: UInt16
    private var listenFD: Int32 = -1
    private let lock = NSLock()
    private var clientFD: Int32 = -1         // guarded by lock
    private var generation: UInt64 = 0          // guarded by lock, independent of OS fd reuse
    private var queuedFrames = 0              // guarded by lock
    private let writeQueue = DispatchQueue(label: "macextend.socket.write", qos:.userInteractive)

    // Stats, logged every 2 s (guarded by lock)
    private var sentFrames = 0, sentBytes = 0, drops = 0
    private var viewport=[Int](),presentation=[Int]()
    private var presentationTime=0.0
    func report(viewport:[Int]?=nil,presentation:[Int]?=nil,connection:UInt64) {
        lock.lock();defer{lock.unlock()}
        guard generation==connection,clientFD>=0 else{return}
        if let viewport {self.viewport=viewport;self.presentation=[]}
        if let presentation {
            self.presentation=presentation
            presentationTime=ProcessInfo.processInfo.systemUptime
        }
    }
    private var statsTimer: DispatchSourceTimer?

    init(port: UInt16) { self.port = port }

    func start() throws {
        listenFD = socket(AF_INET, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw ProtocolError(description: "socket() failed: errno \(errno)") }
        var yes: Int32 = 1
        setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1") // loopback only: nothing reachable from the network
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(listenFD, 2) == 0 else {
            throw ProtocolError(description: "cannot listen on 127.0.0.1:\(port) (errno \(errno)); is another host running?")
        }
        Log.info("listening on 127.0.0.1:\(port)")
        Thread.detachNewThread { [weak self] in self?.acceptLoop() }
        startStats()
    }

    // Match the controller's private pipe request to this exact loopback
    // socket. A new reader, USB client or stale connection cannot inherit it.
    func matches(_ connection:UInt64,source:UInt16)->Bool {
        lock.lock();defer{lock.unlock()}
        guard source>1024,clientFD>=0,connection==generation else{return false}
        var addr=sockaddr_in()
        var size=socklen_t(MemoryLayout<sockaddr_in>.size)
        let result=withUnsafeMutablePointer(to:&addr) { p in
            p.withMemoryRebound(to:sockaddr.self,capacity:1){getpeername(clientFD,$0,&size)}
        }
        return result==0 && addr.sin_family==AF_INET && addr.sin_addr.s_addr==inet_addr("127.0.0.1") &&
            UInt16(bigEndian:addr.sin_port)==source
    }

    var hasClient: Bool { lock.lock(); defer { lock.unlock() }; return clientFD >= 0 }

    /// Scope every write to its originating transport, including late VideoToolbox output.
    /// Unscoped PONG and shutdown messages snapshot the open connection immediately.
    func send(_ data: Data, to connection: UInt64? = nil) {
        lock.lock()
        guard clientFD >= 0, connection == nil || connection == generation else { lock.unlock(); return }
        let id = generation
        lock.unlock()
        enqueue(data, isFrame: false, to:id)
    }

    /// Queues a FRAME. Returns false (dropped) when >3 frames are waiting and this is not a keyframe.
    @discardableResult
    func sendFrame(_ data: Data, keyframe: Bool, to connection: UInt64) -> Bool {
        lock.lock()
        guard clientFD >= 0, connection == generation else { lock.unlock(); return false }
        if queuedFrames >= Config.maxQueuedFrames && (!keyframe || queuedFrames >= Config.maxQueuedFrames + 1) {
            drops += 1
            lock.unlock()
            return false
        }
        queuedFrames += 1
        lock.unlock()
        enqueue(data, isFrame: true, to:connection)
        return true
    }

    /// Waits until queued writes are flushed (used before exit so BYE gets out).
    func flush() { writeQueue.sync {} }

    /// Ends the current client connection (the reader thread notices and cleans up).
    func dropClient(_ connection:UInt64) {
        lock.lock()
        defer { lock.unlock() }
        if clientFD >= 0, connection == generation { shutdown(clientFD, SHUT_RDWR) }
    }

    // The bridge still enforces its own liveness and first-frame deadlines.
    func useWirelessReadTimeout(_ connection:UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard clientFD >= 0, connection == generation else { return }
        var timeout = timeval(tv_sec: 7, tv_usec: 0)
        setsockopt(clientFD,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
    }

    private func enqueue(_ data: Data, isFrame: Bool, to connection: UInt64) {
        writeQueue.async { [self] in
            lock.lock()
            guard clientFD >= 0, generation == connection else { lock.unlock(); return }
            let fd = clientFD
            lock.unlock()
            let ok = writeAll(fd, data)
            if !ok { dropClient(connection) }
            lock.lock()
            defer { lock.unlock() }
            guard generation == connection else { return }
            if isFrame { queuedFrames -= 1 }
            if ok {
                if isFrame { sentFrames += 1 }
                sentBytes += data.count
            }
        }
    }

    private func acceptLoop() {
        while true {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 { if errno == EINTR { continue }; Log.error("accept failed: errno \(errno)"); return }
            lock.lock()
            if clientFD >= 0 {
                lock.unlock()
                Log.info("refused a second connection (only one phone at a time)")
                close(fd)
                continue
            }
            var on: Int32 = 1
            setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var timeout = timeval(tv_sec: Config.linkTimeoutSeconds, tv_usec: 0) // silent 3 s → dead link
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            clientFD = fd
            generation &+= 1
            let connection = generation
            queuedFrames = 0
            viewport=[];presentation=[]
            sentFrames = 0; sentBytes = 0; drops = 0
            lock.unlock()
            Log.info("phone connected")
            delegate?.clientConnected(connection)
            Thread.detachNewThread { [weak self] in self?.readLoop(fd) }
        }
    }

    private func readLoop(_ fd: Int32) {
        var reason = "closed"
        while true {
            guard let header = readExact(fd, 5) else { reason = "connection closed or timed out"; break }
            let type = header[0]
            let length = Int(header[1]) << 24 | Int(header[2]) << 16 | Int(header[3]) << 8 | Int(header[4])
            guard length <= Config.maxMessageBytes else { reason = "message too large (\(length) bytes)"; break }
            guard let payload = length == 0 ? Data() : readExact(fd, length) else { reason = "connection closed"; break }
            do {
                delegate?.received(try parseIncoming(type: type, payload: payload))
            } catch {
                reason = "\(error)"
                break
            }
        }
        shutdown(fd, SHUT_RDWR)
        // Invalidate before draining. Nothing queued during the drain can target
        // the next accept, even if the kernel recycles this same file descriptor.
        lock.lock(); generation &+= 1; lock.unlock()
        writeQueue.sync {}
        Log.info("phone disconnected: \(reason)")
        delegate?.clientDisconnected()
        lock.lock()
        close(fd)
        clientFD = -1
        lock.unlock()
    }

    private func readExact(_ fd: Int32, _ count: Int) -> Data? {
        var buf = [UInt8](repeating: 0, count: count)
        var got = 0
        while got < count {
            let n = buf.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + got, count - got, 0) }
            if n > 0 { got += n } else if n < 0 && errno == EINTR { continue } else { return nil }
        }
        return Data(buf)
    }

    private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.send(fd, raw.baseAddress! + sent, raw.count - sent, 0)
                if n > 0 { sent += n } else if n < 0 && errno == EINTR { continue } else { return false }
            }
            return true
        }
    }

    private func startStats() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            lock.lock()
            let (frames, bytes, dropped) = (sentFrames, sentBytes, drops)
            sentFrames = 0; sentBytes = 0; drops = 0
            let connected = clientFD >= 0
            let dimensions=viewport
            let report=ProcessInfo.processInfo.systemUptime-presentationTime<4.5 ? presentation:[]
            lock.unlock()
            guard connected else { return }
            StreamStats.publish(frames:frames,bytes:bytes,drops:dropped,viewport:dimensions,presentation:report)
            let avgKB = frames > 0 ? Double(bytes) / Double(frames) / 1024 : 0
            // Round-trip time is measured and logged on the phone (PING/PONG carry its clock).
            Log.info(String(format: "stats: %.1f fps sent, avg frame %.1f KB, %.1f Mbit/s, %d drops",
                            Double(frames) / 2, avgKB, Double(bytes) * 8 / 2 / 1_000_000, dropped))
        }
        t.resume()
        statsTimer = t
    }
}
