import Foundation
import CoreMedia
import CoreVideo

/// Exercise the real compression callback with large idle gaps, a burst,
/// and a final isolated change. The transport must see the source clock.
@main enum EncoderCadence {
    static func main() {
        let rate: Int32 = 144, frames = 160
        let width = 2880, height = 1800
        guard let encoder = Encoder(codec: .hevc, width: width, height: height, fps: Int(rate), bitrateMbps: 115) else { fatalError("HEVC") }
        var images: [CVPixelBuffer] = []
        for i in 0..<8 {
            var image: CVPixelBuffer?
            let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
            precondition(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,attrs,&image)==0)
            let pb = image!
            CVPixelBufferLockBaseAddress(pb, [])
            for p in 0..<2 {
                let base = CVPixelBufferGetBaseAddressOfPlane(pb,p)!
                let stride = CVPixelBufferGetBytesPerRowOfPlane(pb,p)
                memset(base,p == 0 ? 55 : 128,stride*CVPixelBufferGetHeightOfPlane(pb,p))
                if p == 0 { for y in 20..<260 { memset(base+y*stride+50+i*48,195,150) } }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            images.append(pb)
        }
        let clock = CMClockGetHostTimeClock()
        let pts = (0..<frames).map { i -> CMTime in
            let gap = i < 6 ? i : (i == frames-1 ? 7 : 6)
            return CMTime(value: Int64(79000 + i + gap*64),timescale: rate)
        }
        let lock = NSLock()
        var delivered: [CMTime] = []
        var times: [Double] = []
        var delays: [Double] = []
        encoder.onOutput = { sample, capture in
            lock.lock()
            defer { lock.unlock() }
            let i = delivered.count
            precondition(sample.totalSampleSize > 0 && i < frames)
            precondition(abs(sample.presentationTimeStamp.seconds - Double(i)/Double(rate)) < 0.00001)
            delivered.append(capture)
            delays.append((CMClockGetTime(clock).seconds - times[i])*1000)
        }
        let start = CMClockGetTime(clock).seconds
        for i in 0..<frames {
            let target = start + CMTimeSubtract(pts[i],pts[0]).seconds
            let remaining = target - CMClockGetTime(clock).seconds
            if remaining > 0 { Thread.sleep(forTimeInterval:remaining) }
            lock.lock()
            times.append(CMClockGetTime(clock).seconds)
            lock.unlock()
            encoder.encode(images[i%images.count], pts: pts[i])
        }
        encoder.flush()
        encoder.invalidate()
        lock.lock()
        defer { lock.unlock() }
        precondition(delivered == pts)
        let warm = delays[7..<(frames-1)].sorted()
        print("PASS all \(frames) original timestamps retained across idle, 144 Hz burst and final change. HEVC burst median ms \(String(format:"%.2f",warm[warm.count/2])) p95 \(String(format:"%.2f",warm[warm.count*95/100]))")
    }
}
