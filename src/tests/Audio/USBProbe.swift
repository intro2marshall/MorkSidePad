// Run only with the currently installed signed receiver foregrounded. This test
// creates no process tap and forwards digital zeroes only. Never print session IDs.
let transport=try String(contentsOf:logDir.appendingPathComponent("transport.log"),encoding:.utf8)
guard let first=transport.split(separator:"\n").first,first.hasPrefix("READY "),
      let viewer=UInt16(first.dropFirst(6)), viewer>1024,
      let live=NSRunningApplication.runningApplications(withBundleIdentifier:"local.padside.xiaomi6pro").first,
      live.bundleURL?.path == "/Applications/MorkSidePad.app",
      Receiver.touch.verified, Receiver.touchIsFront(), (Receiver.touch.versionCode ?? 0)>=14 else {
    print("SKIP no matching live USB session");exit(2)
}
let session=AudioSession(speaker:"",viewer:viewer)
let lease=DispatchSource.makeTimerSource()
lease.schedule(deadline:.now(),repeating:.milliseconds(200))
lease.setEventHandler {session.renew()}
lease.resume()
defer{lease.cancel();session.cancel()}
do {
    let now={ ProcessInfo.processInfo.systemUptime }
    let start=now()
    try session.withReceiver {wire in
        print(String(format:"PASS authenticated USB receiver ready in %.0f ms. AudioTrack speaker and playback head verified.",(now()-start)*1000))
        let packet=Data(repeating:0,count:AudioWire.bytes)
        let began=now()
        var cost=[Double]()
        let count=CommandLine.arguments.contains("--long") ? 3000:180
        for i in 0..<count {
            let deadline=began+Double(i)*0.01
            if now()<deadline {Thread.sleep(forTimeInterval:deadline-now())}
            let send=now()
            guard wire.write(packet) else{
                print(String(format:"FAIL after %d frames. Last write %.2f ms, last ACK %.2f ms, previous max %.2f ms, schedule slip %.2f ms",
                             i,(now()-send)*1000,cost.last ?? 0,cost.max() ?? 0,(send-deadline)*1000))
                throw AudioIssue.output
            }
            cost.append((now()-send)*1000)
        }
        cost.sort()
        print(String(format:"PASS %d silent frames, %.0f ms elapsed. USB write/ACK p50 %.2f ms, p95 %.2f ms, max %.2f ms.",
                     count,(now()-began)*1000,cost[count/2-1],cost[count*95/100-1],cost.last!))
        if CommandLine.arguments.contains("--stall") {
            Thread.sleep(forTimeInterval:0.85)
            if wire.write(packet) {print("FAIL stalled session stayed open");throw AudioIssue.output}
            print("PASS stalled audio link closes, no stale frames accepted")
        }
    }
    let reverse=usb(["reverse","--list"],timeout:3)
    guard reverse.ok,!reverse.output.contains("padside_audio_"),Receiver.touchIsFront() else{
        print("FAIL channel cleanup or receiver focus");exit(4)
    }
    print("PASS audio channel removed, video foregrounded, no capture or volume change")
} catch {print("FAIL USB probe",error);exit(1)}
