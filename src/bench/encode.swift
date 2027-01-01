import VideoToolbox
import CoreMedia
import Foundation
import CoreVideo
import Darwin
func time() -> Double {Double(DispatchTime.now().uptimeNanoseconds)/1e9}
func run(_ w:Int,_ h:Int,_ format:CMVideoCodecType,_ low:Bool,_ speed:Bool,_ n:Int){
 let encname=format == kCMVideoCodecType_HEVC ? "HEVC":"H264"
 let spec=[kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder:true,kVTVideoEncoderSpecification_EnableLowLatencyRateControl:low] as CFDictionary
 var sess:VTCompressionSession?=nil
 let status=VTCompressionSessionCreate(allocator:nil,width:Int32(w),height:Int32(h),codecType:format,encoderSpecification:spec,imageBufferAttributes:nil,compressedDataAllocator:nil,outputCallback:nil,refcon:nil,compressionSessionOut:&sess)
 guard status==0,let s=sess else {print("creation failed",status);return}
 defer {VTCompressionSessionInvalidate(s)}
 func set(_ key:CFString,_ val:CFTypeRef) {let st=VTSessionSetProperty(s,key:key,value:val);if st != 0 {print(key,st,terminator:" ")}}
 if #available(macOS 26,*),speed {
    var available:CFTypeRef?
    let ret=VTSessionCopyProperty(s,key:kVTCompressionPropertyKey_SupportedPresetDictionaries,allocator:nil,valueOut:&available)
    if ret==0,let settings=(available as? [String:Any])?[kVTCompressionPreset_HighSpeed as String] as? [String:Any] {
        print("speed keys",settings.keys.sorted(),terminator:" ");_=VTSessionSetProperties(s,propertyDictionary:settings as CFDictionary)
    } else {print("not supported",ret,terminator:" ")}
 }
 set(kVTCompressionPropertyKey_RealTime,kCFBooleanTrue)
 set(kVTCompressionPropertyKey_AllowFrameReordering,kCFBooleanFalse)
 set(kVTCompressionPropertyKey_ExpectedFrameRate,144 as CFNumber)
 set(kVTCompressionPropertyKey_AverageBitRate,115000000 as CFNumber)
 set(kVTCompressionPropertyKey_DataRateLimits,[Double(115000000)*1.5/8,1.0] as CFArray)
 set(kVTCompressionPropertyKey_MaxKeyFrameInterval,432 as CFNumber)
 set(kVTCompressionPropertyKey_ProfileLevel,(format==kCMVideoCodecType_HEVC ? kVTProfileLevel_HEVC_Main_AutoLevel:kVTProfileLevel_H264_High_AutoLevel))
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
 var stamps=[Double](),miss=0,bytes=0
 for i in 0..<(n+16) {
    if slots.wait(timeout:.now()+1) == .timedOut {print("timeout");break}
    let code=VTCompressionSessionEncodeFrame(s,imageBuffer:images[i%9],presentationTimeStamp:CMTime(value:Int64(i),timescale:144),duration:.invalid,frameProperties:nil,infoFlagsOut:nil) { err,_,sample in
        if err==0,let sample {stamps.append(time());bytes+=sample.totalSampleSize} else {miss+=1}
        slots.signal()
    }
    if code != 0 {miss+=1;slots.signal()}
 }
 VTCompressionSessionCompleteFrames(s,untilPresentationTimeStamp:.invalid)
 if stamps.count>20 {
    let fps=Double(stamps.count-17)/(stamps.last!-stamps[16])
    print(encname,w,h,"low",low,"speed",speed,String(format:"%.1f fps, %.0f MPixels/s",fps,fps*Double(w*h)/1e6),"miss",miss,"bytes/frame",bytes/stamps.count)
 } else {print("too few frames",stamps.count)}
 fflush(stdout)
}
for (w,h) in [(2880,1800),(2560,1600),(2304,1440),(1920,1200)] {
 for format in [kCMVideoCodecType_HEVC,kCMVideoCodecType_H264] {
    for (low,speed) in [(true,false),(false,false),(false,true)] {
        if w<2880 && (!low || speed) {continue}
        autoreleasepool{run(w,h,format,low,speed,120)}
    }
 }
}
