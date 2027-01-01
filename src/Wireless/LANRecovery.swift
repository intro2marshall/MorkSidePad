import Foundation

/// One budget covers all failed handshakes, missing first frames and brief
/// recoveries. A stable stream earns a fresh budget. Manual stop always wins.
struct LANRecovery {
    static let budget:TimeInterval = 45
    static let stable:TimeInterval = 8
    private(set) var until:TimeInterval?
    private(set) var attempts = 0
    private var connectedAt:TimeInterval?
    mutating func didRender(at now:TimeInterval) {
        connectedAt = now
    }
    mutating func delay(at now:TimeInterval) -> TimeInterval? {
        if let connectedAt, now-connectedAt >= Self.stable { self = LANRecovery() }
        connectedAt = nil
        if until == nil { until = now + Self.budget }
        // Do not flood an unavailable tablet or spin while roaming.
        let waits:[TimeInterval] = [0.42,0.85,1.35,2,2.8]
        let wait = waits[min(attempts,waits.count-1)]
        guard let until, now + wait < until, attempts < 20 else {return nil}
        attempts += 1
        return wait
    }
    func canStart(at now:TimeInterval) -> Bool { until.map{now < $0} ?? false }
}
