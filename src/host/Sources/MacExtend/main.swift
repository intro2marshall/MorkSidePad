import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ScreenCaptureKit

// macextend: run | display | selftest | doctor   (see README / SPEC section 6.1)
Log.setup()
let args = Array(CommandLine.arguments.dropFirst())
let command = args.first ?? "help"
let rest = Array(args.dropFirst())

/// SIGINT/SIGTERM → `cleanup()` then exit 0. Never leaves a ghost display behind.
var signalSources: [DispatchSourceSignal] = []
func onSignals(_ cleanup: @escaping () -> Void) {
    for sig in [SIGINT, SIGTERM] {
        signal(sig, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
        src.setEventHandler {
            Log.info("stopping…")
            cleanup()
            exit(0)
        }
        src.resume()
        signalSources.append(src)
    }
}

switch command {
case "run":
    let config = Config.parse(rest)
    Log.info("MacExtend host: codec \(config.codec.rawValue), \(config.fps) fps, \(config.bitrateMbps) Mbit/s, hiDPI \(config.hiDPI) sizing \(config.sizing == .manual ? String(config.scale):config.sizing.rawValue)")
    if config.input {NSApplication.shared.setActivationPolicy(.accessory)}
    let session = Session(config: config)
    do { try session.start() } catch { fail("\(error)") }
    onSignals { session.shutdown() }
    if let ownerString = ProcessInfo.processInfo.environment["PADSIDE_OWNER_PID"],
       let owner = Int32(ownerString), owner > 1 {
        if getppid()==owner && config.input {
            Thread.detachNewThread {
                while let line=readLine(),getppid()==owner {
                    let parts=line.split(separator:" ")
                    guard parts.count==2,let port=UInt16(parts[0]),port>1024,
                          parts[1]=="0" || parts[1]=="1" else{continue}
                    session.switchDisplay(source:port,mirrored:parts[1]=="1")
                }
            }
        }
        Thread.detachNewThread {
            while getppid() == owner { Thread.sleep(forTimeInterval: 1.0) }
            kill(getpid(), SIGTERM)
        }
    }
    Log.info("waiting for the phone (start the app, or use scripts/run.sh)")
    if config.input {NSApplication.shared.run()} else {CFRunLoopRun()}

case "display":
    let config = Config.parse(rest)
    guard config.width > 0, config.height > 0 else { fail("usage: macextend display --width W --height H [--dpi D] [--hidpi|--no-hidpi] [--match-main|--touch-reference|--scale S]") }
    let display = VirtualDisplay(name: config.name, hiDPI: config.hiDPI, scale: config.scale, hz:config.fps, nativePoints:config.nativePoints, sizing:config.sizing)
    guard display.create(widthPx: config.width, heightPx: config.height, dpi: config.dpi) else { exit(1) }
    Log.info("display ready; drag a window onto it. Ctrl+C removes it.")
    onSignals { DispatchQueue.main.sync { display.destroy() } }
    CFRunLoopRun()

case "selftest":
    exit(SelfTest.run(synthetic: !rest.contains("--main-display")))

case "doctor":
    let v = ProcessInfo.processInfo.operatingSystemVersion
    var size = 0
    sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
    var chip = [CChar](repeating: 0, count: max(size, 1))
    sysctlbyname("machdep.cpu.brand_string", &chip, &size, nil, 0)
    func mark(_ ok: Bool) -> String { ok ? "OK " : "NO " }
    print("macOS            \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)  \(mark(v.majorVersion >= 14))(need 14+)")
    print("chip             \(String(cString: chip))")
    print("Screen Recording \(mark(CGPreflightScreenCaptureAccess()))(System Settings → Privacy & Security → Screen & System Audio Recording → MacExtend)")
    print("Accessibility    \(mark(AXIsProcessTrusted()))(System Settings → Privacy & Security → Accessibility → MacExtend)")
    print("Post events      \(mark(CGPreflightPostEventAccess()))")
    print("HEVC encoder     \(mark(Encoder.hardwareAvailable(.hevc)))(hardware)")
    print("H.264 encoder    \(mark(Encoder.hardwareAvailable(.h264)))(hardware)")
    print("CGVirtualDisplay \(mark(NSClassFromString("CGVirtualDisplay") != nil))(private API present)")
    print("executable       \(Bundle.main.executablePath ?? "?")")

case "set-mode": // internal: VirtualDisplay runs this in a child process
    guard rest.count == 5, let id = UInt32(rest[0]), let w = Int(rest[1]), let h = Int(rest[2]) else { exit(2) }
    exit(VirtualDisplay.setMode(displayID: id, pointW: w, pointH: h, hiDPI: rest[3] == "1",hz:Int(rest[4]) ?? 144))

default:
    print("""
    usage: macextend <command>
      run [--port 27183] [--codec auto|hevc|h264] [--fps 144] [--bitrate 115] [--hidpi|--no-hidpi]
          [--match-main|--touch-reference|--scale 1.5] [--input|--no-input] [--native-points] [--name "MorkSidePad"]
      display --width W --height H [--dpi D] [--hidpi|--no-hidpi] [--match-main|--touch-reference|--scale S]
      selftest [--synthetic|--main-display]
      doctor
    """)
    exit(command == "help" || command == "--help" ? 0 : 2)
}
