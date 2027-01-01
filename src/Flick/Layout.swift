import Foundation
import CoreGraphics

enum Side: String { case left = "左", right = "右" }
enum MoveAction { case send, recall }
enum Scope: Int, CaseIterable {
    case all = 0, current = 1
    static func load(from defaults: UserDefaults) -> Scope {
        Scope(rawValue: defaults.integer(forKey: "swipe.scope")) ?? .all
    }
    func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: "swipe.scope")
    }
}

struct Display: Equatable {
    let id: UInt32
    let bounds: CGRect
    let usable: CGRect
}

struct Layout: Equatable {
    let main: Display
    let pad: Display
    let others: [Display]

    // The tablet's destination is always the built-in display. The trackpad
    // keeps its existing route to the user's primary display.
    func forTablet(builtIn:(UInt32)->Bool) -> Layout? {
        let computers = [main] + others
        let internalScreens = computers.filter { builtIn($0.id) }
        guard internalScreens.count == 1, let mac = internalScreens.first else { return nil }
        return Layout(main:mac,pad:pad,others:computers.filter { $0.id != mac.id })
    }

    var side: Side? {
        if pad.bounds.maxX <= main.bounds.minX + 1 { return .left }
        if pad.bounds.minX >= main.bounds.maxX - 1 { return .right }
        return nil
    }

    func action(isLeft: Bool) -> MoveAction? {
        guard let side else { return nil }
        return isLeft == (side == .left) ? .send : .recall
    }

    func owner(of rect: CGRect) -> UInt32? {
        var best: UInt32?, area: CGFloat = 0
        for d in [main, pad] + others {
            let piece = rect.intersection(d.bounds)
            guard !piece.isEmpty else { continue }
            let value = piece.width * piece.height
            if value > area {
                best = d.id
                area = value
            } else if value == area { best = nil }
        }
        return best
    }

    // Keep the relative placement (left, centered, right, etc.) and native point
    // size. Shrink only when necessary. AX uses points from the top left.
    static func map(_ rect: CGRect, from a: CGRect, to b: CGRect, resizable: Bool) -> CGRect {
        let scale = resizable ? min(1, b.width / max(rect.width,1), b.height / max(rect.height,1)) : 1
        let size = CGSize(width: max(1, (rect.width * scale).rounded(.down)),
                          height: max(1, (rect.height * scale).rounded(.down)))
        func offset(_ pos: CGFloat, _ oldRange: CGFloat, _ newRange: CGFloat) -> CGFloat {
            let fraction = oldRange > 0 ? min(1, max(0, pos / oldRange)) : 0.5
            return (fraction * max(0,newRange)).rounded()
        }
        return CGRect(x: b.minX + offset(rect.minX - a.minX, a.width - rect.width, b.width - size.width),
                      y: b.minY + offset(rect.minY - a.minY, a.height - rect.height, b.height - size.height),
                      width: size.width, height: size.height)
    }
}

// A temporary missing route (display reconfiguration or wake) is not
// proof of a different session. Do not strand a batch during that gap.
struct WindowBatch {
    private var last: [UInt32] = []
    mutating func resetNeeded(_ route:Layout?, ended:Bool=false) -> Bool {
        guard ended || route != nil else{return false}
        let pair=ended ? [] : route.map {[$0.main.id,$0.pad.id]} ?? []
        defer {last=pair}
        return !last.isEmpty && last != pair
    }
}

struct SavedPlacement {
    let frame: CGRect
    let usable: CGRect
    func restored(on display: Display, resizable: Bool) -> CGRect {
        if display.usable == usable { return frame }
        return Layout.map(frame, from: usable, to: display.usable, resizable: resizable)
    }
}
