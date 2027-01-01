import VideoToolbox
import CoreMedia
import Foundation
import CoreVideo
import Darwin
func time() -> Double {Double(DispatchTime.now().uptimeNanoseconds)/1e9}
func run(_ w:Int,_ h:Int,_ format:CMVideoCodecType,_ low:Bool,_ window:Int,_ n:Int){
 let encname=format == kCMVideoCodecType_HEVC ? "HEVC":"H264"
 let spec=[kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder:true,kVTVideoEncoderSpecification_EnableLowLatencyRateControl:low] as CFDictionary
 var sess:VTCompressionSession?=nil
 let status=VTCompressionSessionCreate(allocator:nil,width:Int32(w),height:Int32(h),codecType:format,encoderSpecification:spec,imageBufferAttributes:nil,compressedDataAllocator:nil,outputCallback:nil,refcon:nil,compressionSessionOut:&sess)
 guard status==0,let s=sess else {print("creation failed",status);return}
 defer {VTCompressionSessionInvalidate(s)}
 func set(_ key:CFString,_ val:CFTypeRef) {let st=VTSessionSetProperty(s,key:key,value:val);if st != 0 {print(key,st,terminator:" ")}}
 set(kVTCompressionPropertyKey_RealTime,kCFBooleanTrue)
 set(kVTCompressionPropertyKey_AllowFrameReordering,kCFBooleanFalse)
 set(kVTCompressionPropertyKey_ExpectedFrameRate,144 as CFNumber)
 set(kVTCompressionPropertyKey_AverageBitRate,115000000 as CFNumber)
 set(kVTCompressionPropertyKey_DataRateLimits,[Double(115000000)*1.5/8,1.0] as CFArray)
 set(kVTCompressionPropertyKey_MaxKeyFrameInterval,432 as CFNumber)
 set(kVTCompressionPropertyKey_ProfileLevel,(format==kCMVideoCodecType_HEVC ? kVTProfileLevel_HEVC_Main_AutoLevel:kVTProfileLevel_H264_High_AutoLevel))
 if window>0 {set(kVTCompressionPropertyKey_MaxFrameDelayCount,window as CFNumber)}
 VTCompressionSessionPrepareToEncodeFrames(s)
 var images=[CVPixelBuffer]()
 for idx in 0..<9 {
    var p:CVPixelBuffer?=nil
    let attrs=[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary
    guard CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,attrs,&p)==0,let pixel=p else {return}
    CVPixelBufferLockBaseAddress(pixel,[])
    let stride=CVPixelBufferGetBytesPerRowOfPlane(pixel,0)
    let luma=CVPixelBufferGetBaseAddressOfPlane(pixel,0)!
    memset(luma,42,stride*h)
    memset(CVPixelBufferGetBaseAddressOfPlane(pixel,1)!,120,CVPixelBufferGetBytesPerRowOfPlane(pixel,1)*h/2)
    for y in 200..<400 { memset(luma+y*stride+200+idx*20,190,128) }
    CVPixelBufferUnlockBaseAddress(pixel,[])
    images.append(pixel)
 }
 let slots=DispatchSemaphore(value:6)
 var stamps=[Double](),delay=[Double](),miss=0,bytes=0
 var t0=time()
 for i in 0..<(n+16) {
    if i==1 {
        usleep(85000);print("idle first",stamps.count,terminator:" ")
        t0=time()-Double(i)/144
    }
    let until=t0+Double(i)/144-time()
    if until>0 {usleep(useconds_t(until*1e6))}
    if slots.wait(timeout:.now()+1) == .timedOut {print("timeout");break}
    let submitted=time()
    let code=VTCompressionSessionEncodeFrame(s,imageBuffer:images[i%9],presentationTimeStamp:CMTime(value:Int64(i),timescale:144),duration:.invalid,frameProperties:nil,infoFlagsOut:nil) { err,_,sample in
        if err==0,let sample {stamps.append(time());delay.append(1000*(time()-submitted));bytes+=sample.totalSampleSize} else {miss+=1}
        slots.signal()
    }
    if code != 0 {miss+=1;slots.signal()}
 }
 usleep(95000);print("received before flush",stamps.count,"of",n+16,terminator:" ")
 VTCompressionSessionCompleteFrames(s,untilPresentationTimeStamp:.invalid)
 if stamps.count>20 {
    let fps=Double(stamps.count-17)/(stamps.last!-stamps[16])
    print(encname,w,h,"low",low,"frames",window, "p50/p95(ms)", Int(delay.sorted()[delay.count/2]),Int(delay.sorted()[delay.count*95/100]),String(format:"%.1f fps, %.0f MPixels/s",fps,fps*Double(w*h)/1e6),"miss",miss,"bytes/frame",bytes/stamps.count)
 } else {print("too few frames",stamps.count)}
 fflush(stdout)
}
for window in [-1,1,2,3,4] {
    autoreleasepool{run(2880,1800,kCMVideoCodecType_HEVC,false,window,144)}
}
