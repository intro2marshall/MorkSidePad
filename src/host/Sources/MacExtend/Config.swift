import Foundation

enum Codec: String { case auto, hevc, h264 }

/// All options and tuning constants. Defaults follow SPEC section 6.1.
struct Config {
    var port: UInt16 = 27183
    var bind = "127.0.0.1"
    var codec = Codec.auto
    var fps = 144
    var bitrateMbps = 115.0
    var hiDPI = true
    enum Sizing:String {case main, touch, manual}
    var sizing = Sizing.manual
    var scale = 1.5
    var input = true
    var nativePoints = false
    var name = "MorkSidePad"
    // `display` subcommand only
    var width = 0
    var height = 0
    var dpi = 0

    // Tuning constants (not CLI options)
    static let reconnectGraceSeconds = 4.0
    // Keep the display, not the capture stream, across brief Wi-Fi outages.
    static let wirelessGraceSeconds = 52.0

    // Preserve USB and the user's bitrate cap. A congested Wi-Fi link
    // changes rate control in-place without rebuilding the virtual display.
    func videoRate(wireless:Int,tier:UInt8)->Double {
        guard (30...144).contains(wireless) else{return bitrateMbps}
        let limits:[Double]=wireless<=60 ? [36,23,17,11]:[56,33,24,16]
        return min(bitrateMbps,limits[min(Int(tier),limits.count-1)])
    }
    static let linkTimeoutSeconds = 3
    static let maxQueuedFrames = 3
    static let maxMessageBytes = 64
    static let doubleTapMs = 300

    /// Parses `--key value` style options. Exits with a message on bad input.
    static func parse(_ args: [String]) -> Config {
        var c = Config()
        var i = 0
        func value() -> String {
            i += 1
            guard i < args.count else { fail("missing value for \(args[i - 1])") }
            return args[i]
        }
        while i < args.count {
            switch args[i] {
            case "--port": c.port = need(UInt16(value()), "bad --port")
            case "--bind": c.bind = value()
            case "--codec": c.codec = need(Codec(rawValue: value()), "--codec must be auto, hevc or h264")
            case "--fps": c.fps = need(Int(value()), "bad --fps")
            case "--bitrate": c.bitrateMbps = need(Double(value()), "bad --bitrate")
            case "--hidpi": c.hiDPI = true
            case "--no-hidpi": c.hiDPI = false
            case "--match-main": c.sizing = .main
            case "--touch-reference": c.sizing = .touch
            case "--scale": c.sizing = .manual; c.scale = need(Double(value()), "bad --scale")
            case "--no-input": c.input = false
            case "--input": c.input = true
            case "--native-points": c.nativePoints = true
            case "--name": c.name = value()
            case "--width": c.width = need(Int(value()), "bad --width")
            case "--height": c.height = need(Int(value()), "bad --height")
            case "--dpi": c.dpi = need(Int(value()), "bad --dpi")
            case "--wifi", "--i-understand":
                fail("Wi-Fi mode (Milestone 7) is not built; USB only")
            default: fail("unknown option \(args[i])")
            }
            i += 1
        }
        if c.bind != "127.0.0.1" { fail("--bind other than 127.0.0.1 requires --wifi (not built)") }
        if !(1...144).contains(c.fps) { fail("--fps must be 1...144") }
        if !c.scale.isFinite || c.scale < 1 || c.scale > 3 { fail("--scale must be 1.0...3.0") }
        if c.sizing != .manual && (c.nativePoints || !c.hiDPI) {fail("physical sizing requires HiDPI")}
        return c
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write("macextend: \(message)\n".data(using: .utf8)!)
    exit(2)
}

func need<T>(_ value: T?, _ message: String) -> T {
    guard let value else { fail(message) }
    return value
}
