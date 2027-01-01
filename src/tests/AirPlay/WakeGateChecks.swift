import Foundation
import CoreGraphics

@main enum WakeGateChecks {
    static func main() {
        let console=kCGSessionOnConsoleKey as String,login=kCGSessionLoginDoneKey as String
        let session:[String:Any]=[console:true,login:true,kCGSessionUserIDKey as String:501]
        precondition(WakeGate.unlocked(session,uid:501))
        precondition(!WakeGate.unlocked(nil,uid:501) && !WakeGate.unlocked(session,uid:502))
        for key in [console,login,"CGSSessionScreenIsLocked"] {
            var invalid=session
            invalid[key]=(key=="CGSSessionScreenIsLocked")
            precondition(!WakeGate.unlocked(invalid,uid:501))
        }
        print("PASS locked, wrong user, login incomplete, inactive and absent console")
        let a=WakeGate.Target(id:15,uuid:"first")
        let b=WakeGate.Target(id:26,uuid:"second")
        var gate=WakeGate()
        var clock:TimeInterval=0
        func step(_ screen:WakeGate.Screen = .ready(a),active:Bool=true,busy:Bool=false,
                  running:Bool=false,after:TimeInterval=0.1)->WakeGate.Decision {
            clock+=after
            return gate.evaluate(screen,sessionReady:active,otherDisplay:busy,running:running,now:clock)
        }
        precondition(WakeGate.delays.count<8 && WakeGate.delays.reduce(0,+)<6)
        for screen in [WakeGate.Screen.absent,.changing,.ready(a)] {
            precondition(step(screen,active:false) == .recheck)
        }
        precondition(step(.changing) == .recheck)
        precondition(step(busy:true) == .recheck)
        precondition(step() == .launch(a))
        for _ in 0..<500 {precondition(step() == .idle)}
        print("PASS delayed display mode, locked or inactive console, existing private display and 500 duplicate events")

        // Stay closed after an explicit quit, even if screen metrics, sleep
        // or another display briefly obscure the current AirPlay target.
        gate=WakeGate()
        precondition(step(running:true) == .idle)
        precondition(step() == .idle)
        precondition(step(.absent) == .recheck)
        precondition(step(.absent,active:false,after:100) == .recheck)
        precondition(step(.absent,after:100) == .recheck)
        precondition(step(after:0.3) == .idle)
        gate.removed(b.id)
        precondition(step(.changing) == .recheck)
        precondition(step(after:50) == .idle)
        gate.removed(a.id)
        precondition(step(after:0.01) == .launch(a))
        precondition(step() == .idle)
        print("PASS existing app, user quit, sleep and resume, transient absence, unrelated removal and rapid reconnection")

        for interval in WakeGate.delays {
            precondition(step(.absent,after:interval) == .recheck)
        }
        precondition(step() == .launch(a))
        gate.failed(a)
        precondition(step() == .launch(a))
        precondition(step(.ready(b)) == .launch(b))
        gate.failed(a)
        precondition(step(.ready(b)) == .idle)
        print("PASS confirmed disconnect, retry after failed open, stale callback and changed target")
    }
}
