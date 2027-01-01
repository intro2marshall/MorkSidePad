import Foundation

/// Wire protocol v1 (SPEC section 5): [u8 type][u32 length][payload], big-endian.
enum MsgType: UInt8 {
    case hello = 0x01, resize = 0x02, touch = 0x03, keyframeRequest = 0x04, ping = 0x05
    case linkQuality = 0x0a, presentation = 0x0b
    case config = 0x81, frame = 0x82, pong = 0x85, bye = 0x86
}

struct Hello {
    let version, width, height, dpi: Int
    let maxFps: Int
    let codecMask: UInt8
    var supported:Bool {
        guard (320...4096).contains(width),(320...4096).contains(height),
              width*height<=4096*2560,(70...1000).contains(dpi),
              width%2==0,height%2==0,codecMask & 3 != 0 else{return false}
        if version==1 {return (1...144).contains(maxFps)}
        return version==2 && (30...144).contains(maxFps) && codecMask & 0x7c == 0
    }
    var wirelessRate:Int {
        if version==2 {return codecMask & 0x80 != 0 ? maxFps:0}
        if maxFps==60 && codecMask==2 {return 60}
        return maxFps==144 && codecMask==0x82 ? 144:0
    }
}
struct Touch { let action, pointerId, pointerCount: Int; let x, y: Int } // x/y: 0...65535

enum Incoming {
    case hello(Hello)
    case resize(width: Int, height: Int, dpi: Int)
    case touch(Touch)
    case keyframeRequest
    case ping(UInt64)
    case linkQuality(UInt8)
    case presentation([Int])
}

struct ProtocolError: Error, CustomStringConvertible { let description: String }

/// Reads big-endian integers from a payload; throws if it runs short.
struct PayloadReader {
    private let data: [UInt8]
    private var pos = 0
    init(_ data: Data) { self.data = [UInt8](data) }

    mutating func u8() throws -> UInt8 {
        guard pos < data.count else { throw ProtocolError(description: "payload too short") }
        defer { pos += 1 }
        return data[pos]
    }
    mutating func u16() throws -> Int { Int(try u8()) << 8 | Int(try u8()) }
    mutating func u64() throws -> UInt64 {
        var v: UInt64 = 0
        for _ in 0..<8 { v = v << 8 | UInt64(try u8()) }
        return v
    }
}

func parseIncoming(type: UInt8, payload: Data) throws -> Incoming {
    var r = PayloadReader(payload)
    switch MsgType(rawValue: type) {
    case .hello:
        guard payload.count==10 else{throw ProtocolError(description:"invalid hello length")}
        return .hello(Hello(version: try r.u16(), width: try r.u16(), height: try r.u16(), dpi: try r.u16(),
                            maxFps: Int(try r.u8()), codecMask: try r.u8()))
    case .presentation:
        guard payload.count==10 else{throw ProtocolError(description:"invalid presentation length")}
        let values=try (0..<5).map{_ in try r.u16()}
        guard (1000...5000).contains(values[0]),values[1]<=values[0]/4+8,
              values[2]<=5000,values[3]<=values[0],values[4]<=values[1] else{
            throw ProtocolError(description:"invalid presentation sample")
        }
        return .presentation(values)
    case .resize: return .resize(width: try r.u16(), height: try r.u16(), dpi: try r.u16())
    case .touch:
        return .touch(Touch(action: Int(try r.u8()), pointerId: Int(try r.u8()), pointerCount: Int(try r.u8()),
                            x: try r.u16(), y: try r.u16()))
    case .keyframeRequest: return .keyframeRequest
    case .ping: return .ping(try r.u64())
    case .linkQuality:
        let tier=try r.u8()
        guard payload.count==1,tier<=3 else{throw ProtocolError(description:"invalid link quality")}
        return .linkQuality(tier)
    default: throw ProtocolError(description: "unknown message type 0x\(String(type, radix: 16))")
    }
}

extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

/// Frames a message: header + payload.
func encodeMessage(_ type: MsgType, _ payload: Data = Data()) -> Data {
    var d = Data(capacity: 5 + payload.count)
    d.append(type.rawValue)
    d.appendBE(UInt32(payload.count))
    d.append(payload)
    return d
}

func configMessage(codec: Codec, width: Int, height: Int, parameterSets: Data) -> Data {
    var p = Data()
    p.append(codec == .hevc ? 2 : 1)
    p.appendBE(UInt16(width))
    p.appendBE(UInt16(height))
    p.append(parameterSets)
    return encodeMessage(.config, p)
}

func frameMessage(keyframe: Bool, ptsMicros: UInt64, accessUnit: Data) -> Data {
    var p = Data(capacity: 9 + accessUnit.count)
    p.append(keyframe ? 1 : 0)
    p.appendBE(ptsMicros)
    p.append(accessUnit)
    return encodeMessage(.frame, p)
}

func pongMessage(_ echoed: UInt64) -> Data {
    var p = Data()
    p.appendBE(echoed)
    return encodeMessage(.pong, p)
}
