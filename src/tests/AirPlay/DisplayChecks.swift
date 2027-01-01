import AppKit

@main enum DisplayChecks {
    static func main() {
        func matches(_ s:String)->Bool{AirDisplay.matches(s,vendor:1633775724,model:1634300528)}
        let name="padside - Pad 6 Pro"
        for suffix in ["", "（隔空播放）"," (AirPlay)"," (Diffusion AirPlay)"] {precondition(matches(name+suffix))}
        for suffix in [" Max"," 2","()", " (AirPlay) 2", " (AirPlay) (2)", "\n"] {precondition(!matches(name+suffix))}
        for name in ["MorkSidePad - Xiaomi Pad 6 Pro","MorkSidePad - Generic_Tablet (AirPlay)","MorkSidePad - A-132（隔空播放）"] {precondition(matches(name))}
        for name in ["MorkSidePad - ","MorkSidePad - Air\\n","MorkSidePad - A (1) (AirPlay)","MorkSidePad - "+String(repeating:"X",count:29)] {precondition(!matches(name))}
        precondition(!AirDisplay.matches(name,vendor:0x4d45,model:0x0606))
        precondition(!AirDisplay.matches(name,vendor:1633775724,model:0))
        for i in 0...8 {
            let pass=AirDisplay.supported(main:i==1,mirror:i==2,active:i != 3,asleep:i==4,
                       rotation:i==5 ? 90:0,width:i==6 ? 1440:i==7 ? 4320:2304,height:i==8 ? 0:1440)
            precondition(pass == (i==0))
        }
        if ProcessInfo.processInfo.environment["MORK_OFFLINE"]=="1" {
            precondition(AirDisplay.current([])==nil)
            print("PASS synthetic AirPlay display identity, mirror, power, geometry and absent display")
            return
        }
        precondition(!AirDisplay.verify(["--airplay-touch","0"]))
        print("PASS localized AirPlay target, unrelated displays, mirror/main/rotation/power/geometry and stale proofs")
        if let target=AirDisplay.current(){
            print("Read-only display check:",target.summary,"multitouch:",AirDisplay.verify(target.proofArguments))
            if let path=CommandLine.arguments.dropFirst().first {
                let proof=Process()
                proof.executableURL=URL(fileURLWithPath:path);proof.arguments=target.proofArguments
                try! proof.run();proof.waitUntilExit()
                precondition(proof.terminationStatus==(AirDisplay.verify(target.proofArguments) ? 0:1))
                print("PASS independent packaged readback agrees with current system")
            }
        }
    }
}
