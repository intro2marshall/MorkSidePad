import CoreMedia
import CoreVideo
import Foundation

/// The display on the Pad should show the last movement even if the encoder
/// was busy when animation stopped. Keep the newest change, never a FIFO of
/// old positions. All window operations run on Capturer.queue.
final class StreamEncoder {
    private struct Frame {
        let buffer: CVPixelBuffer
        let pts: CMTime
        let arrived: Double
    }
    private let queue: DispatchQueue
    private let encoder: Encoder
    // At 5.2 MP the M5 HEVC unit pipelines several frames. Two slots
    // starved it even when capture delivered 144 distinct images per second.
    private var window = FrameWindow<Frame>(capacity: 4)
    private var start: Double = 0
    private var captured: Double = 0, queued: Double = 0, encoded: Double = 0
    private var maxEncode: Double = 0
    private var completed = 0, lastReplaced = 0
    private var active = true
    init(_ encoder: Encoder, on queue: DispatchQueue) {
        self.encoder = encoder
        self.queue = queue
    }

    func accept(_ buffer: CVPixelBuffer, _ pts: CMTime) {
        dispatchPrecondition(condition: .onQueue(queue))
        let frame = Frame(buffer: buffer, pts: pts, arrived: CMClockGetTime(CMClockGetHostTimeClock()).seconds)
        if let ready = window.push(frame) { submit(ready) }
    }

    private func submit(_ frame: Frame) {
        let sent = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let received = frame.arrived
        let pts = frame.pts.seconds
        encoder.encode(frame.buffer, pts: frame.pts) { [weak self] in
            let done = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            self?.queue.async { [weak self] in
                guard let self, active else { return }
                let next = window.finished()
                if let next { submit(next) }
                let dt = done - sent
                let age = received - pts
                // ScreenCaptureKit can supply pre-composited frames whose
                // intended presentation is in the future. Keep the signed delta.
                guard abs(age) < 2 && dt >= 0 else { return }
                if start == 0 { start = received }
                completed += 1
                captured += age
                queued += sent - received
                encoded += dt
                maxEncode = max(maxEncode,dt)
                if done - start >= 2 {
                    let toMS = 1000 / Double(completed)
                    Log.info(String(format:"pipeline: %d output, arrival-pts %+.2f ms, waiting %.2f ms, HEVC %.2f ms, max %.2f ms, replaced %d",
                                    completed,captured*toMS,queued*toMS,encoded*toMS,maxEncode*1000,window.replaced-lastReplaced))
                    captured = 0; queued = 0; encoded = 0; maxEncode = 0
                    completed = 0; lastReplaced = window.replaced; start = done
                }
            }
        }
    }

    func close() {
        dispatchPrecondition(condition: .onQueue(queue))
        active = false
        window.close()
    }
}
