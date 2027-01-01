import Foundation
import CoreVideo
import CoreMedia

// Send a synthetic animated test card through the real VideoToolbox path.
// This fixture has no screen-capture, input injection, pairing or USB code.
@main enum Pattern {
    static func main() throws {
        let args=CommandLine.arguments
        guard args.count==6,let width=Int(args[1]),let height=Int(args[2]),
              let fps=Int(args[3]),(30...144).contains(fps),
              let codec=Codec(rawValue:args[4]),codec != .auto,
              (320...4096).contains(width),(320...4096).contains(height),
              let encoder=Encoder(codec:codec,width:width,height:height,fps:fps,bitrateMbps:18)
        else {exit(2)}
        var samples=[CVPixelBuffer]()
        for step in 0..<16 {
            var image:CVPixelBuffer?
            let attrs=[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary
            precondition(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,attrs,&image)==0)
            let buffer=image!
            CVPixelBufferLockBaseAddress(buffer, [])
            for plane in 0..<2 {
                let data=CVPixelBufferGetBaseAddressOfPlane(buffer,plane)!
                let stride=CVPixelBufferGetBytesPerRowOfPlane(buffer,plane)
                let lines=CVPixelBufferGetHeightOfPlane(buffer,plane)
                for y in 0..<lines {
                    let row=data+y*stride
                    if plane==0 {
                        memset(row,Int32(40+y*120/lines),stride)
                        memset(row+step*width/16,230,width/16)
                    } else {
                        memset(row,164,stride)
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer,[])
            samples.append(buffer)
        }
        let hevc=codec == .hevc, lock=NSLock()
        var all=Data(), frames=0
        encoder.onOutput={sample,time in
            lock.lock();defer{lock.unlock()}
            guard let fmt=sample.formatDescription else{return}
            let key=AnnexB.isKeyframe(sample)
            if frames==0,let config=AnnexB.parameterSets(fmt,hevc:hevc) {
                all.append(configMessage(codec:codec,width:width,height:height,parameterSets:config))
            }
            if let au=AnnexB.accessUnit(sample,nalLengthSize:AnnexB.nalLengthSize(fmt,hevc:hevc)) {
                all.append(frameMessage(keyframe:key,ptsMicros:UInt64(time.seconds*1e6),accessUnit:au))
                frames+=1
            }
        }
        for index in 0..<64 {
            encoder.encode(samples[index%samples.count],pts:CMTime(value:Int64(index),timescale:Int32(fps)))
        }
        encoder.flush()
        encoder.invalidate()
        precondition(frames==64 && all.first==0x81)
        try all.write(to:URL(fileURLWithPath:args[5]))
        print("PASS synthetic \(codec.rawValue) \(width)x\(height), \(frames) encoded frames")
    }
}
