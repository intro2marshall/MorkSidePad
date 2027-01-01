import CoreMedia
import Foundation
import VideoToolbox

/// Hardware HEVC/H.264 encoder tuned for low latency: no B-frames, real-time, capped bitrate.
final class Encoder {
    let codec: Codec
    let width: Int, height: Int
    private var session: VTCompressionSession?
    private let lock = NSLock()
    private var forceKey = true // first frame is always a keyframe
    /// Called on a VideoToolbox thread with each encoded frame.
    var onOutput: ((CMSampleBuffer, CMTime) -> Void)?
    private let nominalRate: CMTimeScale
    private var sequence: CMTimeValue = 0

    init?(codec: Codec, width: Int, height: Int, fps: Int, bitrateMbps: Double) {
        nominalRate = CMTimeScale(max(1, fps))
        self.codec = codec
        self.width = width
        self.height = height
        let type = codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        // Apple M5: at 2880x1800, the low-latency RC path runs at ~103 fps.
        // Standard realtime HEVC with no frame reordering measured ~196 fps on this Mac.
        let spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_EnableLowLatencyRateControl: false,
        ]
        var s: VTCompressionSession?
        let status = VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: type,
                                                encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil,
                                                compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        guard status == noErr, let s else {
            Log.error("VTCompressionSessionCreate(\(codec.rawValue), \(width)x\(height)) failed: \(status)")
            return nil
        }
        session = s
        let bitrate = Int(bitrateMbps * 1_000_000)
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, fps as CFNumber)
        set(kVTCompressionPropertyKey_AverageBitRate, bitrate as CFNumber)
        set(kVTCompressionPropertyKey_DataRateLimits, [Double(bitrate) * 1.5 / 8, 1.0] as CFArray)
        // USB guarantees in-order delivery. Refresh on connect, resize, receiver
        // request and any dropped packet. Frequent full-screen IDRs otherwise
        // stall the tablet over USB every three seconds, even on static content.
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, fps * 120 as CFNumber)
        set(kVTCompressionPropertyKey_ProfileLevel,
            codec == .hevc ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_High_AutoLevel)
        VTCompressionSessionPrepareToEncodeFrames(s)
        Log.info("encoder: \(codec.rawValue) \(width)x\(height) @ \(fps) fps, \(bitrateMbps) Mbit/s, hardware, realtime without frame reordering")
    }

    private func set(_ key: CFString, _ value: CFTypeRef?) {
        guard let session else { return }
        let st = VTSessionSetProperty(session, key: key, value: value)
        if st != noErr { Log.info("encoder: property \(key) not accepted (\(st)), continuing") }
    }

    // Called on the capture queue, ordered with encode and before close.
    @discardableResult func adapt(to mbps:Double)->Bool {
        guard let session,mbps>0,mbps<=56 else{return false}
        let bits=Int(mbps*1_000_000)
        let limits=[Double(bits)*1.5/8,1.0] as CFArray
        let average=VTSessionSetProperty(session,key:kVTCompressionPropertyKey_AverageBitRate,value:bits as CFNumber)
        let maximum=VTSessionSetProperty(session,key:kVTCompressionPropertyKey_DataRateLimits,value:limits)
        if average != noErr || maximum != noErr {
            Log.info("encoder: Wi-Fi rate control unavailable (\(average), \(maximum))")
            return false
        }
        Log.info("encoder: Wi-Fi target \(mbps) Mbit/s")
        return true
    }

    func requestKeyframe() { lock.lock(); forceKey = true; lock.unlock() }

    func encode(_ pb: CVPixelBuffer, pts: CMTime, finished: (() -> Void)? = nil) {
        guard let session else { finished?(); return }
        // The hardware's rate controller reacts to long gaps in input PTS
        // by slowing down just when a drag starts. Schedule only actual frames
        // on its nominal timebase. No idle frames are generated. Preserve the
        // original capture timestamp per callback for the receiver clock.
        lock.lock()
        let key = forceKey
        forceKey = false
        let slot = CMTime(value: sequence, timescale: nominalRate)
        sequence += 1
        lock.unlock()
        let props = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: pb, presentationTimeStamp: slot, duration: .invalid,
                                                     frameProperties: props, infoFlagsOut: nil) { [weak self] status, _, sb in
            defer { finished?() }
            guard status == noErr, let sb else {
                if status != noErr { Log.error("encode callback status \(status)") }
                return
            }
            self?.onOutput?(sb, pts)
        }
        if status != noErr {
            Log.error("VTCompressionSessionEncodeFrame failed: \(status)")
            requestKeyframe()
            finished?()
        }
    }

    /// Blocks until queued frames are out (selftest).
    func flush() { if let session { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) } }

    func invalidate() {
        guard let s = session else { return }
        session = nil
        VTCompressionSessionInvalidate(s)
    }

    deinit { invalidate() }

    static func hardwareAvailable(_ codec: Codec) -> Bool {
        let type = codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        let spec = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary
        var encoderID: CFString?
        var props: CFDictionary?
        return VTCopySupportedPropertyDictionaryForEncoder(width: 1920, height: 1080, codecType: type, encoderSpecification: spec,
                                                           encoderIDOut: &encoderID, supportedPropertiesOut: &props) == noErr
    }
}
