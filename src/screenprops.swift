import CoreGraphics
var ids=[CGDirectDisplayID](repeating:0,count:32)
var count:UInt32=0
let result=CGGetActiveDisplayList(32,&ids,&count)
for id in ids.prefix(Int(count)) where CGDisplayIsBuiltin(id)==0 {
    print("display=\(id) vendor=\(String(CGDisplayVendorNumber(id),radix:16)) product=\(String(CGDisplayModelNumber(id),radix:16)) serialIdMatches=\(CGDisplaySerialNumber(id) == 0x06060307)")
}
