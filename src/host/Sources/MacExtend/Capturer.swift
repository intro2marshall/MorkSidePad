import CoreMedia
import Foundation
import ScreenCaptureKit

/// Captures one display with ScreenCaptureKit as NV12 (what the hardware encoder wants).
/// Idle screens produce no frames; `lastBuffer` lets us re-send a keyframe when asked.
final class Capturer: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "macextend.capture", qos:.userInteractive)
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?
    private(set) var lastBuffer: CVPixelBuffer? // only touched on `queue`
    private var stream: SCStream?
    private var configuration: SCStreamConfiguration?
    private var displayID:CGDirectDisplayID=0
    private var wantsCursor=false, showingCursor=false, changingCursor=false
    var touchAware=false // fixed before starting the first stream
    private var mirror:PadMirror?
    private var onStop: (() -> Void)?
    private var samplingStart:Double=0
    private var samples=0
    private var lastSize = CGSize.zero
    private var maxInterval:Double=0
    private var lastTime:Double=0

    func start(displayID: CGDirectDisplayID, width: Int, height: Int, fps: Int, mirror:PadMirror?=nil, onStop:@escaping () -> Void) async throws {
        let display = try await findDisplay(displayID)
        if let mirror, !mirror.valid || mirror.source != displayID {
            throw ProtocolError(description:"mirror changed during capture setup")
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.width = width
        cfg.height = height
        // A physical match can differ from the exact 16:10 pixel ratio by a
        // fraction of one point. Fit both axes to the actual touch surface.
        cfg.captureResolution = .best
        cfg.scalesToFit = true
        cfg.preservesAspectRatio = !DisplaySizing.isPanel(width,height)
        if let mirror {
            guard let size=mirror.sourceSize,let fit=MirrorFit(source:size,width:width,height:height)
                else{throw ProtocolError(description:"invalid mirror size")}
            cfg.preservesAspectRatio=false
            cfg.destinationRect=fit.rect
        }
        // VideoToolbox's expected rate is a rate-control hint, not a clock.
        // Throttle capture only for the 60 fps profile. Keep native cadence
        // for both USB and high-refresh Wi-Fi.
        cfg.minimumFrameInterval = fps==60 ? CMTime(value:1,timescale:60) : .zero
        cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        cfg.queueDepth = 6 // four hardware slots, current image and next capture
        cfg.showsCursor = !touchAware
        cfg.capturesAudio = false
        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        // The first complete frame may arrive before startCapture returns.
        // Bind the stream and callback together on the sample queue.
        queue.sync {
            self.mirror=mirror
            self.stream = s
            self.displayID = displayID
            configuration=cfg
            wantsCursor=cfg.showsCursor;showingCursor=wantsCursor;changingCursor=false
            self.onStop = onStop
            samplingStart = 0; samples = 0; maxInterval = 0; lastTime = 0
        }
        do { try await s.startCapture() } catch {
            queue.sync { stream = nil; configuration=nil; self.onStop = nil; lastBuffer = nil }
            throw error
        }
        Log.info("capture started: display \(displayID) → \(width)x\(height) NV12 @ \(fps) fps")
    }

    func stop() async {
        let previous = queue.sync { () -> SCStream? in
            defer { stream = nil; mirror=nil; configuration=nil; onStop = nil; lastBuffer = nil }
            return stream
        }
        guard let s = previous else { return }
        try? await s.stopCapture()
        Log.info("capture stopped")
    }

    // Hide only in the encoded picture. Never change macOS cursor visibility.
    // A nil point is a touch, not a move from a mouse or trackpad.
    func pointer(_ point:CGPoint?){
        queue.async { [weak self] in
            guard let self,self.stream != nil,self.touchAware else{return}
            let show=point.map{CGDisplayBounds(self.displayID).contains($0)} ?? false
            guard show != self.wantsCursor else{return}
            self.wantsCursor=show
            self.updateCursor()
        }
    }

    private func updateCursor(retry:Bool=true){
        guard !changingCursor,showingCursor != wantsCursor,let s=stream,let cfg=configuration else{return}
        let show=wantsCursor
        changingCursor=true
        lastBuffer=nil
        cfg.showsCursor=show
        s.updateConfiguration(cfg) { [weak self,weak s] error in
            guard let self,let s else{return}
            self.queue.async {
                guard self.stream === s else{return}
                self.changingCursor=false
                if error != nil {
                    Log.error("cursor capture change failed")
                    if retry && self.wantsCursor != self.showingCursor {
                        self.queue.asyncAfter(deadline:.now()+0.05) {
                            guard self.stream === s else{return}
                            self.updateCursor(retry:false)
                        }
                    } else {
                        // Preserve video even if the OS refuses a live update.
                        self.wantsCursor=self.showingCursor
                    }
                    return
                }
                self.showingCursor=show
                self.lastBuffer=nil
                self.updateCursor()
            }
        }
    }

    private func validTarget()->Bool {
        guard let mirror else{return true}
        guard mirror.valid,TouchTargets.unlocked else{
            lastBuffer=nil
            let stop=onStop;onStop=nil;stop?()
            return false
        }
        return true
    }

    /// Re-delivers the last captured image (for KEYFRAME_REQUEST while the screen is idle).
    func redeliverLast() {
        queue.async { [self] in
            guard validTarget(),let pb = lastBuffer else { return }
            onFrame?(pb, CMClockGetTime(CMClockGetHostTimeClock()))
        }
    }

    private func findDisplay(_ id: CGDirectDisplayID) async throws -> SCDisplay {
        for _ in 0..<20 { // the new display can take a moment to show up in SCShareableContent
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            if let d = content.displays.first(where: { $0.displayID == id }) { return d }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw ProtocolError(description: "display \(id) not visible to ScreenCaptureKit")
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard self.stream === stream, type == .screen, validTarget(), sb.isValid, let pb = sb.imageBuffer else { return }
        guard wantsCursor || (!showingCursor && !changingCursor) else{return}
        // Only .complete frames carry a new image; .idle etc. mean "nothing changed".
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: raw) == .complete else { return }
        let pixels = CGSize(width:CVPixelBufferGetWidth(pb),height:CVPixelBufferGetHeight(pb))
        if pixels != lastSize {
            lastSize = pixels
            Log.info("capture buffer: \(Int(pixels.width))x\(Int(pixels.height)) px")
        }
        let time=sb.presentationTimeStamp.seconds
        if samplingStart==0 || time<samplingStart {samplingStart=time;samples=0;lastTime=time}
        samples+=1
        maxInterval=max(maxInterval,time-lastTime)
        lastTime=time
        if time-samplingStart>=2 {
            Log.info(String(format:"capture: %.1f frames/s, longest interval %.2f ms", Double(samples)/(time-samplingStart),maxInterval*1000))
            samplingStart=time;samples=0;maxInterval=0
        }
        lastBuffer = pb
        onFrame?(pb, sb.presentationTimeStamp)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.error("capture stopped by system: \(error.localizedDescription)")
        queue.async { [weak self] in
            if let self, self.stream === stream { self.onStop?() }
        }
    }
}
