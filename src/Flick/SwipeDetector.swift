// A swipe is measured in physical trackpad coordinates, independent of
// macOS's "natural scrolling" setting. A result of true means swipe left.
struct SwipeDetector {
    struct Contact {
        let id: Int32
        let x: Double
        let y: Double
    }

    private var downSince: Double?
    private var lastFrame: Double?
    private var lastSwipe: Double?
    private var origin = [Contact]()
    private var blocked = false

    // Once a gesture has fired or was rejected, ignore it until lift-off.
    // The idle timeout handles drivers that omit the final empty frame.
    mutating func update(_ contacts: [Contact], at now: Double) -> Bool? {
        if contacts.isEmpty || now - (lastFrame ?? now) > 0.35 {
            downSince = nil
            blocked = false
            origin.removeAll(keepingCapacity: true)
        }
        lastFrame = now
        guard !contacts.isEmpty, !blocked else { return nil }
        if downSince == nil { downSince = now }
        let elapsed = now - (downSince ?? now)

        // Allow slightly staggered landings, but not a fourth contact added
        // in the middle of a drag, a fifth finger, or a finger swap.
        // A quick lift and reverse can begin before the cooldown expires.
        // Reject sensor dropouts, then debounce at recognition, not landing.
        let sinceSwipe = now - (lastSwipe ?? -.infinity)
        guard contacts.count <= 4, elapsed <= 0.60, elapsed >= 0,
              sinceSwipe >= 0.06 else { return reject() }
        guard contacts.count == 4 else { return origin.isEmpty ? nil : reject() }

        let points = contacts.sorted { $0.id < $1.id }
        guard points.allSatisfy({ (-0.02...1.02).contains($0.x) && (-0.02...1.02).contains($0.y) }),
              (1..<4).allSatisfy({ points[$0].id != points[$0 - 1].id })
        else { return reject() }
        if origin.isEmpty {
            guard elapsed <= 0.18 else { return reject() }
            origin = points
            return nil
        }

        var dx = 0.0, dy = 0.0
        var least = Double.infinity, most = -Double.infinity
        var bottom = Double.infinity, top = -Double.infinity
        for (p, q) in zip(points, origin) {
            guard p.id == q.id else { return reject() }
            let x = p.x - q.x, y = p.y - q.y
            dx += x / 4
            dy += y / 4
            least = min(least, x)
            most = max(most, x)
            bottom = min(bottom, y)
            top = max(top, y)
        }

        // All four fingertips must move together, ruling out a pinch,
        // spread, vertical Mission Control swipe, or one stationary thumb.
        guard most - least < 0.11, top - bottom < 0.14,
              abs(dy) < max(0.075, abs(dx) * 0.75) else { return reject() }
        guard abs(dx) >= 0.12, elapsed >= 0.02, sinceSwipe >= 0.22,
              dx < 0 ? most < -0.065 : least > 0.065 else { return nil }
        lastSwipe = now
        blocked = true
        return dx < 0
    }

    private mutating func reject() -> Bool? {
        blocked = true
        return nil
    }
}
