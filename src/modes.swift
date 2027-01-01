import AppKit
import ApplicationServices
import CoreGraphics
print("Screen capture",CGPreflightScreenCaptureAccess(),"Post",CGPreflightPostEventAccess(),"AX",AXIsProcessTrusted())
var ids=[CGDirectDisplayID](repeating:0,count:32)
var cnt:UInt32=0
CGGetActiveDisplayList(32,&ids,&cnt)
for i in ids.prefix(Int(cnt)) where CGDisplayVendorNumber(i)==0x4d45 {
 let opts=[kCGDisplayShowDuplicateLowResolutionModes:true] as CFDictionary
 let modes = CGDisplayCopyAllDisplayModes(i,opts) as? [CGDisplayMode] ?? []
 print("id",i,"count",modes.count,"rates",Set(modes.map{$0.refreshRate}))
 for m in modes where [1440, 1800, 1920, 2880].contains(m.width) {print("pt",m.width,m.height,"px",m.pixelWidth,m.pixelHeight,"hz",m.refreshRate,"mode",m.ioDisplayModeID)}
}
