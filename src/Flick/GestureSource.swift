import Foundation
import Darwin

// Local, unsandboxed prototype. MultitouchSupport is a private framework.
// Keep the dependency optional so manual window controls remain usable.
private typealias Device = UnsafeRawPointer
private typealias FrameCallback = @convention(c) (Device?, UnsafeRawPointer?, Int32, Double, Int32) -> Void

private struct Multitouch {
    static let shared = Multitouch()
    let devices: @convention(c) () -> Unmanaged<CFArray>?
    let builtIn: @convention(c) (Device) -> Bool
    let dimensions: @convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
    let subscribe: @convention(c) (Device, FrameCallback) -> Void
    let unsubscribe: @convention(c) (Device, FrameCallback) -> Void
    let start: @convention(c) (Device, Int32) -> Int32
    let stop: @convention(c) (Device) -> Int32

    private init?() {
        // Loaded at most once. Keep the handle open while callbacks may exist.
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }
        guard let list = dlsym(handle, "MTDeviceCreateList"),
              let builtin = dlsym(handle, "MTDeviceIsBuiltIn"),
              let size = dlsym(handle, "MTDeviceGetSensorDimensions"),
              let register = dlsym(handle, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(handle, "MTUnregisterContactFrameCallback"),
              let begin = dlsym(handle, "MTDeviceStart"),
              let end = dlsym(handle, "MTDeviceStop")
        else { dlclose(handle); return nil }
        func bind<T>(_ ptr: UnsafeMutableRawPointer) -> T { unsafeBitCast(ptr, to: T.self) }
        devices = bind(list)
        builtIn = bind(builtin)
        dimensions = bind(size)
        subscribe = bind(register)
        unsubscribe = bind(unregister)
        start = bind(begin)
        stop = bind(end)
    }

    func trackpad(in list: CFArray) -> Device? {
        for i in 0..<CFArrayGetCount(list) {
            guard let device = CFArrayGetValueAtIndex(list, i), builtIn(device) else { continue }
            var rows: Int32 = 0, cols: Int32 = 0
            // Exclude narrow Touch Bars on older MacBook Pro models.
            if dimensions(device, &rows, &cols) == 0, min(rows, cols) >= 10 { return device }
        }
        return nil
    }
}

// Framework-owned memory is valid only during the callback. The 64-bit
// MTTouch layout has a 96-byte stride, with path ID at byte 16, state at
// byte 20 and normalized x/y at bytes 32 and 36. States 3 and 4 are down.
// No raw contact data leaves the callback thread or gets written to disk.
private func receiveFrame(_ device: Device?, _ data: UnsafeRawPointer?, _ count: Int32,
                          _: Double, _: Int32) {
    guard let device, (0...32).contains(count), count == 0 || data != nil else { return }
    var points = [SwipeDetector.Contact]()
    if let data {
        for index in 0..<Int(count) {
            let p = data.advanced(by: index * 96)
            let state = p.loadUnaligned(fromByteOffset: 20, as: Int32.self)
            guard (0...7).contains(state) else { return }
            guard state == 3 || state == 4 else { continue }
            points.append(.init(id: p.loadUnaligned(fromByteOffset: 16, as: Int32.self),
                                x: Double(p.loadUnaligned(fromByteOffset: 32, as: Float.self)),
                                y: Double(p.loadUnaligned(fromByteOffset: 36, as: Float.self))))
        }
    }
    GestureSource.receive(points, from: device)
}

// Start and stop on the main thread. The C callback has no owner pointer,
// so a single locked session also protects against callbacks racing stop().
final class GestureSource {
    private static let lock = NSLock()
    private static var monitored: Device?
    private static var detector = SwipeDetector()
    private static var emit: ((Bool) -> Void)?

    private var device: Device?
    private var list: CFArray? // Retains the selected device until stop completes.
    private var generation = 0
    private let onSwipe: (Bool) -> Void

    init(onSwipe: @escaping (_ isLeft: Bool) -> Void) { self.onSwipe = onSwipe }

    func start() -> String? {
        precondition(Thread.isMainThread)
        guard device == nil else { return nil }
        guard let mt = Multitouch.shared else { return "系统未提供兼容的四指手势接口" }
        guard let devices = mt.devices()?.takeRetainedValue(),
              let pad = mt.trackpad(in: devices) else { return "未找到可用的内建触控板" }

        Self.lock.lock()
        guard Self.monitored == nil else {
            Self.lock.unlock()
            return "手势监听已在运行"
        }
        list = devices
        device = pad
        Self.monitored = pad
        Self.emit = { [weak self, generation] isLeft in
            guard let self, self.generation == generation else { return }
            self.onSwipe(isLeft)
        }
        Self.lock.unlock()

        mt.subscribe(pad, receiveFrame)
        let result = mt.start(pad, 0)
        if result != 0 {
            stop()
            return "无法监听内建触控板（\(result)）"
        }
        return nil
    }

    func stop() {
        precondition(Thread.isMainThread)
        guard let pad = device, let mt = Multitouch.shared else { return }
        generation &+= 1
        Self.lock.lock()
        Self.monitored = nil
        Self.emit = nil
        Self.detector = SwipeDetector()
        Self.lock.unlock()
        mt.unsubscribe(pad, receiveFrame)
        _ = mt.stop(pad)
        device = nil
        list = nil
    }

    deinit { stop() }

    fileprivate static func receive(_ contacts: [SwipeDetector.Contact], from pad: Device) {
        lock.lock()
        defer { lock.unlock() }
        guard monitored == pad else { return }
        let time = ProcessInfo.processInfo.systemUptime
        if let direction = detector.update(contacts, at: time), let deliver = emit {
            DispatchQueue.main.async { deliver(direction) }
        }
    }
}
