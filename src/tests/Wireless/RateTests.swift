// Appended to Encoder.swift by check.sh to inspect the real hardware
// session without exposing any test-only hooks in the release executable.
#if OFFLINE_POLICY
import Foundation
#else
private extension Encoder { var verificationSession:VTCompressionSession?{session} }
#endif
@main private enum RateTests {
    static func main() throws {
        var config=Config()
        for tier:UInt8 in 0...3 {
            guard case .linkQuality(let v)=try parseIncoming(type:10,payload:Data([tier])),v==tier else{fatalError("tier")}
            precondition(config.videoRate(wireless:0,tier:tier)==config.bitrateMbps)
            precondition(config.videoRate(wireless:60,tier:tier)==[36,23,17,11][Int(tier)])
            precondition(config.videoRate(wireless:144,tier:tier)==[56,33,24,16][Int(tier)])
        }
        for data in [Data(),Data([4]),Data([0,0]),Data([24,1])] {
            if (try? parseIncoming(type:10,payload:data)) != nil{fatalError("invalid tier")}
        }
#if !OFFLINE_POLICY
        for fps in [60,144] {
            try verify(config,fps)
        }
#endif
        config.bitrateMbps=10
        precondition(config.videoRate(wireless:60,tier:3)==10)
        precondition(config.videoRate(wireless:144,tier:0)==10)
        print("PASS USB unchanged, local tier limits, malformed input, configured cap")
    }

#if !OFFLINE_POLICY
    static func verify(_ config:Config,_ fps:Int) throws {
        let w=2880,h=1800
        let original=config.videoRate(wireless:fps,tier:0)
        guard let enc=Encoder(codec:.hevc,width:w,height:h,fps:fps,bitrateMbps:original),
              let session=enc.verificationSession else{fatalError("HEVC unavailable")}
        defer {enc.invalidate()}
        var buffers=[CVPixelBuffer]()
        for n in 0..<4 {
            var image:CVPixelBuffer?
            let attrs=[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary
            precondition(CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,attrs,&image)==0)
            let pb=image!
            CVPixelBufferLockBaseAddress(pb,[])
            for plane in 0..<2 {
                let base=CVPixelBufferGetBaseAddressOfPlane(pb,plane)!
                let stride=CVPixelBufferGetBytesPerRowOfPlane(pb,plane)
                memset(base,plane==0 ? 70:128,stride*CVPixelBufferGetHeightOfPlane(pb,plane))
                if plane==0 {for y in 40..<760{memset(base+y*stride+n*76,210,590)}}
            }
            CVPixelBufferUnlockBaseAddress(pb,[])
            buffers.append(pb)
        }
        let lock=NSLock()
        var output=0,sent=0,keys=0
        enc.onOutput={sample,time in
            lock.lock();defer{lock.unlock()}
            precondition(sample.totalSampleSize>0 && time.value==Int64(output))
            if output%24==0 {
                let items=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:true) as! [[CFString:Any]]
                precondition(items.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true)
                keys+=1
            }
            output+=1
        }
        for tier:UInt8 in [0,1,2,3,2,1,0] {
            let rate=config.videoRate(wireless:fps,tier:tier)
            precondition(enc.adapt(to:rate))
            var observed:Unmanaged<CFTypeRef>?
            let status=withUnsafeMutablePointer(to:&observed) { pointer in
                VTSessionCopyProperty(session,key:kVTCompressionPropertyKey_AverageBitRate,
                                      allocator:nil,valueOut:UnsafeMutableRawPointer(pointer))
            }
            precondition(status==noErr)
            precondition((observed?.takeRetainedValue() as? NSNumber)?.intValue==Int(rate*1_000_000))
            // A mode change drains the old capture, then needs a fresh
            // keyframe on the same encoder before enabling touch again.
            enc.flush()
            lock.lock();precondition(output==sent);lock.unlock()
            enc.requestKeyframe()
            for _ in 0..<24 {
                enc.encode(buffers[sent%buffers.count],pts:CMTime(value:Int64(sent),timescale:Int32(fps)))
                sent+=1
            }
        }
        enc.flush()
        lock.lock();defer{lock.unlock()}
        precondition(keys==7 && output==sent && enc.verificationSession === session)
        print("PASS 7 synthetic source transitions drained, first frame independently decodable after each switch")
        print("PASS real HEVC \(fps) fps timebase, 7 rates on one 2880x1800 encoder, \(output)/\(sent) frames in order")
    }
#endif
}
