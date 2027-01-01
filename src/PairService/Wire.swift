import Foundation

// One request per child. No caller-specified key tag, algorithm or generic
// signing operation. Health checks cannot reach the credential implementation.
enum PairServiceRequest: Equatable {
    case check
    case point
    case enroll(Data)
    case challenge(Data)

    static let maximum = 134
    static let ready = Data("MSP-WiFi-1".utf8)
    static func parse(_ packet:Data) -> PairServiceRequest? {
        guard !packet.isEmpty,packet.count<=maximum else{return nil}
        let payload=Data(packet.dropFirst())
        switch packet.first {
        case 0 where payload.isEmpty:return .check
        case 1 where payload.isEmpty:return .point
        case 2 where payload.count==133 && payload.starts(with:"MSP1".utf8) && payload[68]==4:
            return .enroll(payload)
        case 3 where payload.count==36 && (payload.starts(with:"PSW1".utf8) || payload.starts(with:"PSA1".utf8)):
            return .challenge(payload)
        default:return nil
        }
    }
    var packet:Data {
        switch self {
        case .check:return Data([0])
        case .point:return Data([1])
        case let .enroll(data):return Data([2])+data
        case let .challenge(data):return Data([3])+data
        }
    }
    func accepts(_ response:Data) -> Bool {
        switch self {
        case .check:return response==Self.ready
        case .point:return response.count==65 && response.first==4
        case .enroll,.challenge:return (8...72).contains(response.count) && response.first==0x30 &&
            response.dropFirst().first==UInt8(response.count-2)
        }
    }
    var timeout:TimeInterval {
        switch self {
        case .check:return 6
        case .point,.enroll:return 115
        case .challenge(let d):return d.starts(with:"PSA1".utf8) ? 14:295
        }
    }
}

enum PairServiceError:Error {case denied}

