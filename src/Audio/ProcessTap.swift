import AVFAudio
import CoreAudio
import Foundation
import os

struct TapFailure: LocalizedError {
    let errorDescription: String?
    let mayRequireGrant: Bool
    init(_ reason: String, mayRequireGrant: Bool = false) {
        errorDescription = reason
        self.mayRequireGrant = mayRequireGrant
    }
}

enum TapInterruption:Error {case silence, switchFailed}

// One producer (HAL), one consumer (the audio worker). Only raw copies happen
// while the lock is held. Neither side ever waits for the other.
final class TapPackets: @unchecked Sendable {
    private struct Cursor {
        var read = 0, count = 0
        var dropped = false, invalid = false
    }
    private let cursor = OSAllocatedUnfairLock(initialState: Cursor())
    private let memory: UnsafeMutableRawPointer
    private let capacity, stride, planes, channelsPerPlane: Int
    private let input, output: AVAudioPCMBuffer
    private let converter: AVAudioConverter
    private var pending = Data()
    private static let packetBytes = 480 * 4

    init(format: AudioStreamBasicDescription) throws {
        let flags = format.mFormatFlags
        let floating = flags & kAudioFormatFlagIsFloat != 0
        let signed = flags & kAudioFormatFlagIsSignedInteger != 0
        let channels = Int(format.mChannelsPerFrame)
        let perPlane = flags & kAudioFormatFlagIsNonInterleaved != 0 ? 1 : channels
        let rate = format.mSampleRate
        var desc = format
        guard format.mFormatID == kAudioFormatLinearPCM, (1...2).contains(channels),
              rate.isFinite, (8000...192000).contains(rate),
              flags & kAudioFormatFlagIsBigEndian == 0,
              ((floating && !signed && format.mBitsPerChannel == 32) ||
               (signed && !floating && format.mBitsPerChannel == 16)),
              format.mFramesPerPacket == 1, format.mBytesPerFrame == format.mBytesPerPacket,
              format.mBytesPerFrame == perPlane * (floating ? 4 : 2),
              let from = AVAudioFormat(streamDescription: &desc),
              let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000,
                                     channels: 2, interleaved: true),
              let converter = AVAudioConverter(from: from, to: to),
              let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: 2048),
              let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 480)
        else { throw TapFailure("不支持当前音频格式，声音留在 Mac") }
        converter.primeMethod = .none
        converter.dither = false // A denied capture can be indistinguishable from digital silence.
        if channels == 1 { converter.channelMap = [0, 0] }
        self.converter = converter
        self.input = input
        self.output = output
        stride = Int(format.mBytesPerFrame)
        channelsPerPlane = perPlane
        planes = channels / perPlane
        capacity = Int(ceil(rate * 0.05)) // 50 ms upper limit; keep newest frames on overflow.
        let bytes = capacity * stride * planes
        memory = .allocate(byteCount: bytes, alignment: 16)
        memset(memory, 0, bytes)
    }

    deinit { memory.deallocate() }

    // Called directly by the HAL IOProc. Never retain a system-owned buffer.
    func push(_ data: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: data))
        _ = cursor.withLockIfAvailableUnchecked { state in
            guard !state.invalid else { return }
            // The stream can emit an empty callback when HAL rebinds it.
            // No data is consumed. The worker still enforces its stall limit.
            if buffers.isEmpty {return}
            guard buffers.count == planes else { state.invalid = true; return }
            let bytes = Int(buffers[0].mDataByteSize)
            if bytes == 0 { return }
            let total = bytes / stride
            guard bytes % stride == 0 else { state.invalid = true; return }
            let n = min(capacity, total)
            let end = (state.read + state.count) % capacity
            let first = min(n, capacity - end)
            for i in 0..<planes {
                let b = buffers[i]
                guard Int(b.mNumberChannels) == channelsPerPlane, Int(b.mDataByteSize) == bytes,
                      let base = b.mData else { state.invalid = true; return }
                let src = base.advanced(by: (total - n) * stride)
                let dst = memory.advanced(by: i * capacity * stride)
                memcpy(dst.advanced(by: end * stride), src, first * stride)
                if first < n { memcpy(dst, src.advanced(by: first * stride), (n - first) * stride) }
            }
            if state.count + total > capacity {
                state.dropped = true
                state.read = (end + n) % capacity
            }
            state.count = min(capacity, state.count + n)
        }
    }

    // Reasserting the same ASBD during a mute change is harmless. A real
    // format change must invalidate queued samples, even with the same size.
    static func sameFormat(_ a:AudioStreamBasicDescription,_ b:AudioStreamBasicDescription)->Bool {
        a.mSampleRate==b.mSampleRate && a.mFormatID==b.mFormatID &&
        a.mFormatFlags==b.mFormatFlags && a.mBytesPerPacket==b.mBytesPerPacket &&
        a.mFramesPerPacket==b.mFramesPerPacket && a.mBytesPerFrame==b.mBytesPerFrame &&
        a.mChannelsPerFrame==b.mChannelsPerFrame && a.mBitsPerChannel==b.mBitsPerChannel
    }
    // Invoked on the property notification queue, never from the IOProc.
    func invalidate() { cursor.withLock { $0.invalid = true } }

    // Frames queued before the switch have already played locally. Also
    // discard any resampler delay and any incomplete packet from this epoch.
    func discardProbe() -> Bool {
        cursor.withLock { state -> Bool in
            state.count = 0
            state.dropped = true
            return !state.invalid
        }
    }

    private func pull(_ requested: AVAudioPacketCount) -> AVAudioPCMBuffer? {
        let buffers = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
        let limit = min(Int(requested), Int(input.frameCapacity))
        let size = cursor.withLockIfAvailableUnchecked { state -> Int in
            guard !state.invalid, !state.dropped, state.count > 0 else { return 0 }
            let n = min(limit, state.count)
            let first = min(n, capacity - state.read)
            for i in 0..<planes {
                let src = memory.advanced(by: i * capacity * stride)
                let dst = buffers[i].mData!
                memcpy(dst, src.advanced(by: state.read * stride), first * stride)
                if first < n { memcpy(dst.advanced(by: first * stride), src, (n - first) * stride) }
            }
            state.read = (state.read + n) % capacity
            state.count -= n
            return n
        } ?? 0
        guard size > 0 else { return nil }
        input.frameLength = AVAudioFrameCount(size)
        return input
    }

    // All resampling and allocation is on the non-realtime worker. A short
    // input block is not end-of-stream; preserve the partial packet for next time.
    func take() throws -> Data? {
        guard let snapshot = cursor.withLockIfAvailable({ state in
            let info = state
            state.dropped = false
            return info
        }) else { return nil }
        guard !snapshot.invalid else { throw TapFailure("声音设备或格式已改变") }
        if snapshot.dropped { converter.reset(); pending.removeAll(keepingCapacity: true) }
        guard snapshot.count > 0 else { return nil }
        output.frameLength = 0
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { count, disposition in
            guard let block = self.pull(count) else {
                disposition.pointee = .noDataNow
                return nil
            }
            disposition.pointee = .haveData
            return block
        }
        guard status == .haveData || status == .inputRanDry,
              error == nil else { throw TapFailure("音频格式转换失败") }
        let n = Int(output.frameLength) * 4
        if n > 0, let bytes = output.audioBufferList.pointee.mBuffers.mData {
            pending.append(bytes.assumingMemoryBound(to: UInt8.self), count: n)
        }
        guard pending.count >= Self.packetBytes else { return nil }
        let result = Data(pending.prefix(Self.packetBytes))
        pending.removeFirst(Self.packetBytes)
        return result
    }
}

// Do not silence the Mac just because HAL supplied a callback: a denied
// capture may be all zeroes. Never relay locally played probe samples.
struct TapAdmission {
    private var heardSource = false
    private var receiverReady = false
    private var switched = false
    private var silent = 0
    private static let silence = Data(repeating: 0, count: 1920)

    mutating func preflight(_ packet: Data) -> Bool {
        guard !receiverReady, packet.count == Self.silence.count,
              packet.contains(where: { $0 != 0 }) else { return false }
        heardSource = true
        return true
    }

    // The caller supplies this barrier only after READY and the first silent block ACK.
    mutating func confirmReceiver() -> Bool {
        guard heardSource, !receiverReady else { return false }
        receiverReady = true
        return true
    }

    mutating func output(_ packet: Data, switchOutput: () -> Bool) throws -> Data {
        guard receiverReady, packet.count == Self.silence.count else {
            throw TapFailure("尚未确认应用声音和平板扬声器")
        }
        let audible = packet.contains(where: { $0 != 0 })
        if switched {
            // HAL may keep delivering callbacks containing only zeroes after
            // permission loss. Release the mute and recheck without a tap.
            silent = audible ? 0 : silent + 1
            guard silent < 300 else { throw TapInterruption.silence }
            return packet
        }
        if audible {
            silent = 0
            guard switchOutput() else { throw TapInterruption.switchFailed }
            switched = true
        } else {
            silent += 1
            guard silent <= 150 else { throw TapInterruption.silence }
        }
        return Self.silence
    }
}

// Owned by a serial worker. No tap, permission prompt or playback on init.
// The session owner must stop this tap immediately when the Pad is not ready.
final class ProcessTap {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?
    private var packets: TapPackets?
    private var admission = TapAdmission()
    private var speakerUID: String?
    private var armed = false
    private var observers: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private let notices = DispatchQueue(label: "local.padside.audio.format")

    init() {}
    deinit { stop() }

    private static func property<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                    _ initial: T, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var result = initial
        var length = UInt32(MemoryLayout<T>.size)
        let err = withUnsafeMutableBytes(of: &result) { ptr in
            AudioObjectGetPropertyData(id, &address, 0, nil, &length, ptr.baseAddress!)
        }
        return err == noErr && length == MemoryLayout<T>.size ? result : nil
    }

    static func playingProcesses() -> [pid_t: AudioObjectID] {
        guard #available(macOS 14.2, *) else { return [:] }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        var bytes: UInt32 = 0
        let stride = MemoryLayout<AudioObjectID>.stride
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &bytes) == noErr,
              bytes > 0, Int(bytes) % stride == 0 else { return [:] }
        var ids = [AudioObjectID](repeating: 0, count: Int(bytes) / stride)
        let err = ids.withUnsafeMutableBytes { ptr in
            AudioObjectGetPropertyData(system, &address, 0, nil, &bytes, ptr.baseAddress!)
        }
        guard err == noErr else { return [:] }
        var result = [pid_t: AudioObjectID]()
        for id in ids.prefix(Int(bytes) / stride) where id != 0 {
            guard property(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1,
                  let pid = property(id, kAudioProcessPropertyPID, pid_t(0)),
                  pid > 0, pid != getpid() else { continue }
            result[pid] = id
        }
        return result
    }

    private func observe(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         _ packets: TapPackets, unchanged:@escaping @Sendable ()->Bool) throws {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let fn: AudioObjectPropertyListenerBlock = { _, _ in
            if !unchanged(){packets.invalidate()}
        }
        guard AudioObjectAddPropertyListenerBlock(id, &address, notices, fn) == noErr
        else { throw TapFailure("无法监测声音设备变化") }
        observers.append((id, address, fn))
    }

    func start(speaker:String) throws {
        stop()
        guard #available(macOS 14.2, *), !speaker.isEmpty else {throw TapFailure("内建扬声器不可用")}
        var completed=false
        defer {if !completed {stop()}}
        // A single device stream includes background players, audio helpers
        // and future arrivals, but never captures other output devices.
        let desc=CATapDescription(excludingProcesses:[],deviceUID:speaker,stream:0)
        desc.uuid=UUID()
        desc.name="MorkSidePad · 焦点声音"
        desc.isPrivate=true
        desc.isExclusive=true
        if #available(macOS 26.0, *) {desc.isProcessRestoreEnabled=false}
        desc.muteBehavior = .unmuted
        speakerUID=speaker
        guard AudioHardwareCreateProcessTap(desc,&tap)==noErr,tap != 0
        else{throw TapFailure("无法接收应用声音，请检查系统录音授权",mayRequireGrant:true)}
        guard matches(.unmuted) else{throw TapFailure("无法核对内建扬声器")}

        // Tap-only aggregate: never attach physical input or change default output.
        let options: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MorkSidePad · 扬声器",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString,
                                              kAudioSubTapDriftCompensationKey: true]]
        ]
        guard AudioHardwareCreateAggregateDevice(options as CFDictionary, &device) == noErr, device != 0
        else { throw TapFailure("无法建立副屏音频流") }
        // The callback receives the aggregate's virtual format. Never assume
        // it equals the hardware's nominal rate or the tap's pre-mix format.
        guard let stream = Self.property(device, kAudioDevicePropertyStreams, AudioObjectID(0),
                                         scope: kAudioObjectPropertyScopeInput), stream != 0,
              let format = Self.property(stream, kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription())
        else { throw TapFailure("无法确认副屏音频输入格式") }
        let packets = try TapPackets(format: format)
        self.packets = packets
        try observe(stream, kAudioStreamPropertyVirtualFormat, packets) {
            guard let actual=Self.property(stream,kAudioStreamPropertyVirtualFormat,AudioStreamBasicDescription())
            else{return false}
            return TapPackets.sameFormat(format,actual)
        }
        let capture=device
        try observe(capture, kAudioDevicePropertyDeviceIsAlive, packets) {
            Self.property(capture,kAudioDevicePropertyDeviceIsAlive,UInt32(0))==1
        }
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, data, _, _, _ in
            packets.push(data)
        }
        guard status == noErr, let proc else { throw TapFailure("未能建立声音回调") }
        guard AudioDeviceStart(device, proc) == noErr
        else { throw TapFailure("无法启动副屏声音，请检查系统录音授权", mayRequireGrant: true) }
        completed = true
    }

    @available(macOS 14.2, *)
    private func description() -> CATapDescription? {
        guard tap != 0,let speakerUID else{return nil}
        var address=AudioObjectPropertyAddress(mSelector:kAudioTapPropertyDescription,
                 mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        let size=UInt32(MemoryLayout<CATapDescription>.stride)
        var length=size
        var unmanaged:Unmanaged<CATapDescription>?
        let status=AudioObjectGetPropertyData(tap,&address,0,nil,&length,&unmanaged)
        guard status==noErr,length==size,let value=unmanaged?.takeRetainedValue(),
              value.isPrivate,value.isExclusive,value.processes.isEmpty,
              value.deviceUID==speakerUID,value.stream==0 else{return nil}
        return value
    }
    @available(macOS 14.2, *)
    private func matches(_ expected:CATapMuteBehavior)->Bool {description()?.muteBehavior==expected}
    var exclusivelyRouted:Bool {
        // An unattached tap can report .muted while the active path stays
        // audible. Only the tap feeding our running capture device is valid.
        guard #available(macOS 14.2,*),armed,proc != nil,device != 0,
              Self.property(device,kAudioDevicePropertyDeviceIsRunning,UInt32(0))==1 else{return false}
        return matches(.muted)
    }
    // The local speaker is restored as soon as the receiver stops, before
    // tearing down the stream or destroying the aggregate device.
    @available(macOS 14.2, *)
    private func setMuted(_ muted:Bool) -> Bool {
        guard var value=description() else{return false}
        let mode:CATapMuteBehavior=muted ? .muted:.unmuted
        if value.muteBehavior==mode{return true}
        var address=AudioObjectPropertyAddress(mSelector:kAudioTapPropertyDescription,
             mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        let size=UInt32(MemoryLayout<CATapDescription>.stride)
        value.muteBehavior=mode
        let status=withUnsafePointer(to:&value){AudioObjectSetPropertyData(tap,&address,0,nil,size,$0)}
        return status==noErr && matches(mode)
    }
    private func arm() -> Bool {
        guard #available(macOS 14.2,*),!armed,proc != nil,device != 0 else{return false}
        armed=setMuted(true)
        // The isRunning flag may lag the property update until IO resumes.
        // This transition returns only silence. Check running with fresh
        // callback data before releasing even the first nonzero sample.
        return armed
    }
    @discardableResult func restoreSpeaker()->Bool {
        guard armed else{return true}
        guard #available(macOS 14.2,*),setMuted(false) else{return false}
        armed=false
        return true
    }

    // Still unmuted. Confirm that the grant delivers actual program audio
    // before taking focus on Android. No probe bytes leave this process.
    func canHearSource(whileValid:()->Bool,onWaiting:()->Void) throws -> Bool {
        guard let packets else {return false}
        let start=ProcessInfo.processInfo.systemUptime
        var last=start,waiting=false
        while whileValid(){
            let now=ProcessInfo.processInfo.systemUptime
            if let packet=try packets.take() {
                if admission.preflight(packet) {return true}
                last=now
            }else{
                guard now-last<0.5 else{throw TapFailure("未收到应用声音回调")}
                Thread.sleep(forTimeInterval:waiting ? 0.006:0.003)
            }
            // Keep only a local, unmuted probe across short pauses. Never
            // request Android audio focus or send silence during this wait.
            if !waiting && now-start>=0.4 {waiting=true;onWaiting()}
            if now-start>=8{return false}
        }
        return false
    }
    func beginForwarding() -> Bool {
        return packets?.discardProbe()==true && admission.confirmReceiver()
    }

    func take() throws -> Data? {
        // Keep the local mute until the session has flushed the remote
        // track. A conversion error must not briefly enable both outputs.
        guard let packets else {throw TapFailure("副屏音频流已关闭")}
        guard let packet=try packets.take() else{return nil}
        return try admission.output(packet) { arm() && packets.discardProbe() }
    }

    func stop() {
        restoreSpeaker()
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
            self.proc = nil
        }
        for (id, property, block) in observers {
            var address = property
            AudioObjectRemovePropertyListenerBlock(id, &address, notices, block)
        }
        observers.removeAll()
        packets = nil
        admission = TapAdmission()
        speakerUID=nil;armed=false
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if #available(macOS 14.2, *), tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
}
