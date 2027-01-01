// Observe only the built-in display's geometry. Do not activate windows,
// capture screen contents, store hardware IDs or write a display mode.
import Foundation
import CoreGraphics
import Darwin

struct BuiltInMode: Equatable, CustomStringConvertible {
    let width, height, backingWidth, backingHeight: Int
    var description: String { "\(width)x\(height) pt, \(backingWidth)x\(backingHeight) px" }

    static func current() -> BuiltInMode? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return nil }
        let found = ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsActive($0) != 0 }
        guard found.count == 1, let id = found.first, let mode = CGDisplayCopyDisplayMode(id) else { return nil }
        return BuiltInMode(width:mode.width, height:mode.height, backingWidth:mode.pixelWidth, backingHeight:mode.pixelHeight)
    }
}

struct ChangeLog {
    let baseline: BuiltInMode
    var previous: BuiltInMode?
    private(set) var transitions = 0
    private(set) var interruptions = 0
    init(_ baseline: BuiltInMode) { self.baseline=baseline; previous=baseline }
    mutating func record(_ mode: BuiltInMode?) -> Bool {
        guard mode != previous else { return false }
        previous=mode
        if let mode {
            if mode != baseline { transitions += 1 }
        } else {
            interruptions += 1
        }
        return true
    }
    var passed: Bool { transitions == 0 && interruptions == 0 && baseline == previous }
}

let args = Array(CommandLine.arguments.dropFirst())
if args == ["--self-test"] {
    let a = BuiltInMode(width:1710,height:1112,backingWidth:3420,backingHeight:2224)
    let b = BuiltInMode(width:1470,height:956,backingWidth:2940,backingHeight:1912)
    let c = BuiltInMode(width:1710,height:1112,backingWidth:1710,backingHeight:1112)
    var samples=ChangeLog(a)
    precondition(!samples.record(a) && samples.passed)
    precondition(samples.record(b) && !samples.record(b) && samples.record(a) && !samples.passed)
    precondition(samples.record(c) && samples.record(a) && samples.transitions == 2)
    samples=ChangeLog(a)
    precondition(samples.record(nil) && !samples.record(nil) && samples.record(a))
    precondition(samples.interruptions == 1 && !samples.passed)
    print("PASS built-in mode detector catches temporary point or backing changes and observation gaps")
    exit(0)
}
guard args.count == 1, let seconds=Int(args[0]), (1...600).contains(seconds) else {
    print("Usage: swift src/tests/Compatibility/WatchBuiltIn.swift 60")
    exit(2)
}
guard let baseline=BuiltInMode.current() else { print("No single active built-in screen"); exit(2) }
var samples=ChangeLog(baseline)
let start=ProcessInfo.processInfo.systemUptime
func sample() {
    let value=BuiltInMode.current()
    if samples.record(value) {
        let ms=Int((ProcessInfo.processInfo.systemUptime-start)*1000)
        print("At \(ms) ms:",value?.description ?? "display unavailable")
        fflush(stdout)
    }
}
print("Monitoring for \(seconds) seconds. Initial:",baseline)
fflush(stdout)
while ProcessInfo.processInfo.systemUptime-start < Double(seconds) {
    _ = CFRunLoopRunInMode(.defaultMode,0.05,false)
    sample()
}
print(samples.passed ? "PASS" : "CHECK","built-in changes",samples.transitions,"observation gaps",samples.interruptions)
exit(samples.passed ? 0 : 1)
