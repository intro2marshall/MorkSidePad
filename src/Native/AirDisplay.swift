import AppKit

// macOS localizes the suffix, including the parentheses, independently of
// the receiver name. Never infer an AirPlay target from the name alone.
struct AirDisplay:Equatable {
    let id:CGDirectDisplayID
    let uuid:String
    let width,height,hz:Int

    static func matches(_ name:String,vendor:UInt32,model:UInt32)->Bool {
        vendor==1633775724 && model==1634300528 &&
        name.range(of:#"^(?:padside - Pad 6 Pro|MorkSidePad - [A-Za-z0-9_-][A-Za-z0-9 _-]{0,27})(?: *[(（][^()（）\r\n]+[)）])?\z"#,options:.regularExpression) != nil
    }
    static func supported(main:Bool,mirror:Bool,active:Bool,asleep:Bool,rotation:Double,width:Int,height:Int)->Bool {
        !main && !mirror && active && !asleep && rotation==0 && height>0 && width>height && width<=4096
    }
    static func screens()->[NSScreen] {
        NSScreen.screens.filter { s in
            guard let n=number(s) else{return false}
            return matches(s.localizedName,vendor:CGDisplayVendorNumber(n),model:CGDisplayModelNumber(n))
        }
    }
    private static func number(_ s:NSScreen)->CGDirectDisplayID? {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    static func current(_ screens:[NSScreen]=screens())->Self? {
        guard screens.count==1,let n=number(screens[0]),n != 0,
              let mode=CGDisplayCopyDisplayMode(n),
              supported(main:CGDisplayIsMain(n) != 0,mirror:CGDisplayIsInMirrorSet(n) != 0,
                        active:CGDisplayIsActive(n) != 0,asleep:CGDisplayIsAsleep(n) != 0,
                        rotation:CGDisplayRotation(n),width:mode.pixelWidth,height:mode.pixelHeight),
              let ref=CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else{return nil}
        return Self(id:n,uuid:CFUUIDCreateString(nil,ref) as String,
                    width:mode.pixelWidth,height:mode.pixelHeight,hz:Int(mode.refreshRate.rounded()))
    }
    var summary:String {
        "AirPlay  ·  \(width) × \(height)" + (hz>0 ? "  ·  \(hz) Hz":"")
    }
    // Only run this in a fresh AppKit client. The existing NSScreen may
    // have cached its touch capabilities before the digitizer arrived.
    var proofArguments:[String] {
        ["--airplay-touch",String(id),uuid,String(width),String(height),String(hz)]
    }
    static func verify(_ arguments:[String])->Bool {
        guard #available(macOS 27.0,*) else{return false}
        let matches=screens()
        return current(matches)?.proofArguments==arguments &&
            matches.first?.touchCapabilities.contains(.multiTouch)==true
    }
}
