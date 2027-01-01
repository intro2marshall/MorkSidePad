@main
struct SwipeTests {
    typealias Touch = SwipeDetector.Contact
    typealias Sample = (Double, [Touch])

    static func hand(_ x: Double = 0, _ y: Double = 0, count: Int = 4) -> [Touch] {
        (0..<count).map { finger in
            let center = 0.31 + Double(finger) * 0.105
            return Touch(id: Int32(finger), x: center + x, y: 0.50 + y)
        }
    }

    static func main() {
        var passed = 0
        func check(_ name: String, _ samples: [Sample], _ expected: [Bool] = []) {
            var detector = SwipeDetector()
            let result = samples.compactMap { time, touches in detector.update(touches, at: time) }
            precondition(result == expected, "\(name) expected \(expected), received \(result)")
            passed += 1
        }

        let initial = hand()
        let left = hand(-0.16, 0.01), right = hand(0.16, -0.01)
        check("left", [(0, initial), (0.1, left)], [true])
        check("right in reverse reporting order", [(0, initial), (0.1, right.reversed())], [false])
        check("staggered fingertips", [(0, hand(count: 2)), (0.02, hand(count: 3)),
                                        (0.04, initial), (0.13, left)], [true])
        check("single fire until lift", [(0, initial), (0.10, left), (0.20, initial),
                                         (0.46, right), (0.65, left), (0.7, [])], [true])
        check("two discrete opposite swipes", [(0, initial), (0.08, left), (0.13, []),
                                                (0.45, initial), (0.60, right)], [true, false])
        check("fast reverse after lifting", [(0, initial), (0.10, left), (0.15, []),
                                               (0.27, initial), (0.40, right)], [true, false])
        check("fast reverse opposite direction", [(0, initial), (0.10, right), (0.15, []),
                                                    (0.24, initial), (0.31, left), (0.39, left)], [false, true])
        check("reject contact dropout continuing past cooldown", [(0, initial), (0.1, left),
                  (0.11, []), (0.12, initial), (0.19, right), (0.33, right)], [true])
        check("dropped lift frame", [(0, initial), (0.1, left), (0.65, initial), (0.8, right)], [true, false])
        check("brief loss of contact", [(0, initial), (0.1, left), (0.11, []),
                                         (0.12, initial), (0.19, right)], [true])
        check("tap and jitter", [(0, initial), (0.08, hand(0.025)), (0.1, [])])
        check("three-finger drag", [(0, hand(count: 3)), (0.1, hand(-0.19, count: 3))])
        check("extra finger", [(0, hand(count: 5)), (0.08, initial), (0.15, right)])
        check("late fourth finger", [(0, hand(count: 3)), (0.30, initial), (0.40, left)])
        check("lost contact", [(0, initial), (0.06, hand(count: 3)), (0.2, left)])
        check("vertical mission control", [(0, initial), (0.1, hand(-0.01, 0.18)), (0.2, right)])
        check("diagonal", [(0, initial), (0.1, hand(0.17, 0.17))])
        check("slow hold", [(0, initial), (0.25, initial), (0.46, initial), (0.66, right)])
        var pinch = left
        pinch[0] = right[0]
        check("pinch", [(0, initial), (0.12, pinch)])
        var spread = right
        spread[0] = left[0]
        check("spread", [(0, initial), (0.12, spread)])
        var accident = hand(0.18)
        accident[0] = initial[0]
        check("stationary thumb", [(0, initial), (0.11, accident)])
        var bad = right
        bad[0] = Touch(id: 9, x: right[0].x, y: right[0].y)
        check("changed path ID", [(0, initial), (0.13, bad)])
        bad[0] = right[1]
        check("duplicate path ID", [(0, initial), (0.13, bad)])
        bad[0] = Touch(id: 0, x: .nan, y: 0.4)
        check("invalid contact", [(0, initial), (0.1, bad), (0.22, right)])
        print("PASS \(passed) swipe trajectory tests")
    }
}
