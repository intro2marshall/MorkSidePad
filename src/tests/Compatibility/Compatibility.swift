import Foundation

// A pure fixture. The tests must not probe or change a real tablet.
enum Receiver {case touch, standard
    func versionCode(transportID:UInt64?)->Int?{fatalError("Unexpected device query")}
}
struct ResultText {let ok:Bool,output:String}
func usb(_ args:[String],timeout:Double=9,transportID:UInt64?=nil)->ResultText {
    fatalError("Unexpected ADB invocation")
}

@main enum Compatibility {
    static func main() throws {
        func reply(_ modes:String)->String{"Broadcast completed: result=27, data=\"2880,1800,309,\(modes)\""}
        precondition(USBTablet.parse(reply("165"))?.1==[60,144])
        precondition(USBTablet.parse(reply("60|165"))?.1==[60,144])
        precondition(USBTablet.parse(reply("120|144|60|90|120"))?.1==[60,90,120,144])
        for junk in ["","144|","0","144|oops","60|-1","60|1000"] {
            precondition(USBTablet.parse(reply(junk))==nil)
        }
        precondition(USBTablet.parse("Broadcast completed: result=28, data=\"2880,1800,309,144\"")==nil)
        let single="fixture device usb:arm64 product:tablet model:test transport_id:57\nemulator-5590 device transport_id:59"
        precondition(USBTablet.transport(in:single,matching:"usb:arm64")==57)
        precondition(USBTablet.transport(in:single,matching:"usb:other")==nil)
        precondition(USBTablet.transport(in:single+"\nsecond device usb:other transport_id:61",matching:"usb:arm64")==nil)
        precondition(USBTablet.transport(in:"x offline usb:arm64 transport_id:20",matching:"usb:arm64")==nil)
        precondition(USBTablet.transport(in:"x device usb:arm64 transport_id:2 transport_id:2",matching:"usb:arm64")==nil)
        var startup=USBStartup(start:0)
        precondition(startup.receive(result:0,now:0.2) == .wait)
        precondition(startup.receive(result:30,now:0.5) == .confirm)
        precondition(startup.receive(result:30,now:10) == .confirm)
        precondition(startup.receive(result:0,now:14) == .wait)
        precondition(startup.receive(result:26,now:17) == .ready)
        var late=USBStartup(start:0)
        precondition(late.receive(result:30,now:1) == .confirm)
        precondition(late.receive(result:30,now:53) == .timeout)
        var ignored=USBStartup(start:0)
        precondition(ignored.receive(result:26,now:11) == .timeout)
        let r=USBRequest()
        precondition(!r.stopped)
        r.cancel();r.cancel()
        precondition(r.stopped)
        print("PASS USB identity, ambiguous devices, high-rate panels, pending confirmations and timeout")
        var tests=0
        for (w,h,d) in [(2880,1800,309),(2560,1600,280),(2048,1536,264),(1920,1080,195),(1920,1200,240),(1600,900,160),(3840,2160,320)] {
            guard let panel=PadPanel(width:w,height:h,dpi:d) else{fatalError("rejected geometry")}
            precondition(panel==PadPanel(width:h,height:w,dpi:d))
            for logical in [1450,1512,1710,1800] {
                let mm=305.0
                guard let match=panel.match(logical,mm) else{fatalError("no matching mode")}
                // A menu target is 22 logical points. Rounding must stay sub-millimetre.
                precondition(abs(22*panel.millimeters.width/Double(match.width)-22*mm/Double(logical))<0.01)
                precondition(abs(22*panel.millimeters.height/Double(match.height)-22*mm/Double(logical))<0.01)
            }
            precondition(panel.logical(pointsPerMM:.infinity)==nil && panel.logical(pointsPerMM:.nan)==nil)
            for fps in [30,48,50,60,90,120,144] {
                for format:UInt8 in [1,2,3,129,130,131] {
                    var data=Data()
                    for v in [2,w,h,d]{data.appendBE(UInt16(v))}
                    data.append(UInt8(fps));data.append(format)
                    guard case .hello(let request)=try parseIncoming(type:1,payload:data) else{fatalError("not HELLO")}
                    precondition(request.supported && request.wirelessRate==(format>=128 ? fps:0))
                    tests+=1
                }
            }
        }
        let legacy=Hello(version:1,width:2880,height:1800,dpi:309,maxFps:144,codecMask:0x82)
        precondition(legacy.supported && legacy.wirelessRate==144)
        precondition(PadPanel.xiaomi.match(1710,290.5284237303463)==PadDesktop(1393,871))
        precondition(PadPanel(width:4096,height:4096,dpi:160)==nil)
        precondition(PadPanel(width:123,height:196,dpi:160)==nil)
        for (ver,hz,mask) in [(2,29,1),(2,145,1),(2,90,0),(2,60,128),(2,120,5),(3,144,3)] {
            precondition(!Hello(version:ver,width:2880,height:1800,dpi:309,maxFps:hz,codecMask:UInt8(mask)).supported)
        }
        print("PASS \(tests) codec/rate/geometry combinations, legacy HELLO, main-display physical size")
        for (values,valid) in [([2000,284,0,1500,211],true),([1999,96,4,0,0],true),([999,100,0,3,1],false),
                                 ([2001,177,0,2002,1],false),([2000,55,0,123,56],false),([1000,999,0,900,850],false)] {
            var data=Data()
            for v in values{data.appendBE(UInt16(v))}
            let msg=try? parseIncoming(type:0x0b,payload:data)
            precondition((msg != nil)==valid)
        }
        let good=Notification(name:StreamStats.name,object:"12",userInfo:["frames":288,"bytes":1234,"drops":0,"presentation":[2000,270,8,1500,205],"viewport":[2880,1800,309]])
        precondition(StreamStats.read(good,pid:12)?.fps==144 && StreamStats.read(good,pid:13)==nil)
        precondition(StreamStats.read(good,pid:12)?.presentation.last==205)
        for label in ["MorkSidePad - Xiaomi Pad 6 Pro","MorkSidePad - Android_Pad（隔空播放）","padside - Pad 6 Pro (AirPlay)"] {
            precondition(AirDisplay.matches(label,vendor:1633775724,model:1634300528))
            precondition(!AirDisplay.matches(label,vendor:0,model:1634300528))
        }
        precondition(!AirDisplay.matches("MorkSidePad - \n",vendor:1633775724,model:1634300528))
        print("PASS reported frames vs sender samples, malformed reports, old and new AirPlay labels")
    }
}
