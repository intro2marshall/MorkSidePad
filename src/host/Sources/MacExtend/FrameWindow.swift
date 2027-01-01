import Foundation

/// The capture queue owns this window. Limit unencoded input independently
/// from the socket backlog: once encoded, HEVC frames depend on one another.
struct FrameWindow<Frame> {
    let capacity: Int
    private(set) var inFlight = 0
    private(set) var replaced = 0
    private var newest: Frame?
    private var closed = false

    init(capacity: Int = 2) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    mutating func push(_ frame: Frame) -> Frame? {
        guard !closed else { return nil }
        if inFlight < capacity {
            inFlight += 1
            return frame
        }
        if newest != nil { replaced += 1 }
        newest = frame
        return nil
    }

    mutating func finished() -> Frame? {
        guard inFlight > 0 else { return nil }
        if !closed, let last = newest {
            newest = nil
            return last
        }
        inFlight -= 1
        return nil
    }

    mutating func close() {
        closed = true
        newest = nil
    }
}
