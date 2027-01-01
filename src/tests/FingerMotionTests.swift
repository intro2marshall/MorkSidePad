import Foundation
import CoreGraphics

// Deterministic pure-state tests, including negative desktop coordinates.
// No synthetic touches, window lookups or input permissions.
let center=CGPoint(x:-960,y:600)
func at(_ x:Double,_ y:Double)->CGPoint{center+CGPoint(x:x,y:y)}
var m=FingerMotion()
typealias I=FingerMotion.Intent
var checks=0
func ok(_ condition:Bool,_ message:String) {
    if !condition {print("FAILED",message);exit(1)}
    checks+=1
}
func start(_ mouse:Bool=false,_ draggable:Bool=false,_ catchMotion:Bool=false,_ width:Double=1920) {
    m.down(center,time:0,manual:mouse,scale:width/2880,draggable:draggable,catching:catchMotion)
}
// A physical mouse movement before the first few millimetres of a pan
// must not swallow the scroll, steal the cursor or produce a delayed click.
start()
ok(m.keepPendingPan() && m.keepPendingPan(), "pending direct pan survives physical pointer motion")
ok(m.move(at(0,24),count:1,time:0.045)==[.beginPan(center),.pan(CGPoint(x:0,y:24))],"pending pan delivered to its own window")
ok(m.windowScrollOnly && !m.keepPendingPan(), "active pan keeps the window route")
_ = m.up(at(0,24),time:0.19)
start()
ok(!m.windowScrollOnly && m.keepPendingPan() && m.up(center,time:0.06)==[.end],"no shared click after takeover")
start()
ok(m.keepPendingPan() && m.expire(time:0.72).isEmpty && m.up(center,time:0.73)==[.end],"no context menu after takeover")
start(false,true)
ok(m.keepPendingPan() && m.move(at(25,0),count:1,time:0.1).isEmpty && m.up(center,time:0.2)==[.end],"do not start a drag after takeover")
start()
ok(m.keepPendingPan() && m.move(at(0,20),count:1,time:0.3).isEmpty,"late drag suppressed")
start()
ok(m.keepPendingPan() && m.move(center,count:2,time:0.03).isEmpty && m.mode == .done,"no second-contact command after pointer takeover")
start(true)
ok(!m.windowScrollOnly && !m.keepPendingPan(),"mouse mode never borrows the pending pan rule")
for hz in [60,120,144,240,500,1000] {
    start()
    for i in 1...hz/2 {
        let t=Double(i)/Double(hz)
        _=m.move(at(0,600*t),count:1,time:t)
    }
    let ends=m.up(at(0,300),time:0.502)
    if case .endPan(let speed)=ends.first {
        ok(abs(speed.y-600)<12 && speed.x==0,"consistent coast speed at \(hz) Hz")
    }else{ok(false,"missing inertial phase")}
}
for w:Double in [1184,1393,1440,1920,2880] {
    start(false,false,false,w)
    ok(m.move(at(2,3),count:1,time:0.06)==[],"jitter")
    ok(m.up(at(1,3),time:0.07)==[.tap(center),.end],"tap")
    ok(m.idle,"tap ends")
    start(false,false,false,w)
    ok(m.expire(time:0.549)==[],"early context")
    ok(m.expire(time:0.56)==[.context(center)],"hold menu")
    ok(m.expire(time:1)==[],"menu only once")
    ok(m.up(at(17,31),time:2)==[.end],"no click after menu")
    start(false,false,false,w)
    ok(m.move(at(0,-30),count:1,time:0.05)==[.beginPan(center),.pan(CGPoint(x:0,y:-30))],"swipe scrolls")
    ok(m.move(at(0,-86),count:1,time:0.075)==[.pan(CGPoint(x:0,y:-56))],"follow finger")
    let lift=m.up(at(0,-86),time:0.08)
    if case .endPan(let v)=lift.first {ok(v.y < -185 && v.length<=3200 && v.x==0,"negative momentum")} else {ok(false,"coast")}
    start(false,false,false,w)
    _=m.move(at(-52,5),count:1,time:0.04)
    ok(m.up(at(-52,5),time:0.315)==[.endPan(.zero),.end],"stop before lift")
    start(false,false,false,w)
    _=m.move(at(0,66),count:1,time:0.04)
    ok(m.up(at(0,66),time:0.05,cancelled:true)==[.endPan(.zero),.end],"cancel pan")
    start(false,false,true,w)
    ok(m.up(center,time:0.07)==[.end],"touch to stop without tap")
    start(false,true,false,w)
    ok(m.move(at(20,20),count:1,time:0.05)==[.beginDrag(center),.drag(at(20,20))],"window title or slider")
    ok(m.up(at(20,20),time:0.09)==[.endDrag(at(20,20)),.end],"drag release")
    start(false,false,false,w)
    ok(m.move(at(0,23),count:1,time:0.240)==[.beginDrag(center),.drag(at(0,23))],"hold then drag")
    ok(m.up(at(30,22),time:0.56)==[.drag(at(30,22)),.endDrag(at(30,22)),.end],"drag end position")
    start(true,false,false,w)
    ok(m.move(at(40,2),count:1,time:0.017)==[.beginDrag(center),.drag(at(40,2))],"mouse")
    ok(m.stop(time:0.02,cancelled:true)==[.endDrag(at(40,2))],"cancel releases drag")
    start(false,false,false,w)
    ok(m.move(at(70,0),count:2,time:0.04)==[],"second finger no jump")
    ok(m.move(at(70,20),count:2,time:0.066)==[.beginPan(at(70,0)),.pan(CGPoint(x:0,y:20))],"two finger pan")
    _=m.move(at(0,40),count:1,time:0.07)
    ok(m.up(center,time:0.12)==[.end],"no leftover click")
    start(false,false,false,w)
    m.detail(x:32968,y:32768)
    _=m.move(center,count:2,time:0.045)
    m.detail(x:33028,y:32768)
    ok(m.move(at(1,0),count:2,time:0.058)==[.pinch(center,1.3)],"pinch out")
    m.detail(x:32898,y:32768)
    ok(m.move(at(1,0),count:2,time:0.087)==[.pinch(center,0.5)],"pinch in")
    ok(m.up(at(50,0),time:0.24)==[.end],"no click after zoom")
    start(false,false,false,w)
    m.detail(x:32968,y:32768)
    _=m.move(center,count:2,time:0.045)
    m.detail(x:32888,y:32928)
    ok(m.move(center,count:2,time:0.085)==[.turn(center,1)],"rotate clockwise")
    ok(m.up(center,time:0.105)==[.end],"turn end")
    start(false,false,false,w)
    _=m.move(center,count:2,time:0.015)
    _=m.move(center,count:3,time:0.028)
    ok(m.move(at(0,-147),count:3,time:0.13)==[.desktops(center,1)],"three-finger up")
    ok(m.up(center,time:0.25)==[.end],"three finger no click")
    start(false,false,false,w)
    ok(m.up(center,time:0.06,cancelled:true)==[.end],"cancelled tap")
}
for width:Double in [1184,1393,1440,1920,2880] {
    for delay in TouchOptions.Delay.allCases {
        m.menuInterval=delay.seconds
        start(false,false,false,width)
        ok(m.expire(time:delay.seconds-0.012).isEmpty,"protected early release")
        ok(m.up(center,time:delay.seconds+0.008)==[.context(center),.end],"hold survives a delayed timer")
        start(false,false,false,width)
        ok(m.move(at(16,-31),count:1,time:0.29)==[.beginDrag(center),.drag(at(16,-31))],"hold then move cancels menu")
        ok(m.expire(time:delay.seconds+0.1).isEmpty,"no context while dragging")
        ok(m.up(at(16,-31),time:delay.seconds+0.3)==[.endDrag(at(16,-31)),.end],"no duplicate button release")
    }
    m.menuInterval=FingerMotion.menuDelay
    m.allowMomentum=false
    start(false,false,false,width)
    _=m.move(at(2,80),count:1,time:0.04)
    ok(m.up(at(2,80),time:0.042)==[.endPan(.zero),.end],"no inertial tail when disabled")
    m.allowMomentum=true
    start(false,false,false,width)
    m.detail(x:33068,y:32768)
    _=m.move(center,count:2,time:0.02)
    m.detail(x:32918,y:32508)
    ok(m.move(center,count:2,time:0.12)==[.turn(center,-1)],"counter-clockwise")
    ok(m.move(center,count:1,time:0.2)==[],"no phantom tap on second contact release")
    ok(m.up(center,time:0.23)==[.end],"consume remaining contact")
    start(false,false,false,width)
    _=m.move(at(0,8),count:2,time:0.1)
    _=m.move(at(0,8),count:3,time:0.11)
    ok(m.move(at(0,-100),count:3,time:1.4).isEmpty,"slow three-contact motion never opens overview")
    _=m.up(center,time:1.42)
    start(false,false,false,width)
    m.detail(x:33068,y:32768)
    _=m.move(center,count:2,time:0.04)
    m.detail(x:65535,y:32768)
    ok(m.move(at(1,0),count:2,time:0.10)==[],"ignore invalid contact separation")
    ok(m.up(at(1,0),time:0.11)==[.end],"no tap after malformed zoom input")
}
for width:Double in [1184,1393,1440,1920,2880] {
    func startThree(_ manual:Bool=false){
        start(manual,false,false,width)
        _=m.move(center,count:2,time:0.013)
        _=m.move(center,count:3,time:0.022)
    }
    startThree()
    ok(m.move(at(-3,164),count:3,time:0.15)==[.desktops(center,2)],"three-finger down targets App Exposé")
    ok(m.move(at(2,282),count:3,time:0.18).isEmpty,"only one App Exposé action")
    ok(m.up(at(2,282),time:0.21)==[.end],"no click after App Exposé")
    startThree(true)
    ok(m.move(at(0,155),count:3,time:0.08).isEmpty,"three-finger down in mouse mode is ignored")
    ok(m.up(at(0,155),time:0.09)==[.end],"mouse mode ignores lift")
    startThree()
    ok(m.move(at(116,122),count:3,time:0.12).isEmpty,"diagonal scroll cannot open an overview")
    ok(m.move(at(134,204),count:3,time:0.16)==[.desktops(center,2)],"can settle into a clear vertical swipe")
    _=m.up(center,time:0.17)
    startThree()
    ok(m.move(at(172,-25),count:3,time:0.12).isEmpty,"horizontal motion does not synthesize a shortcut")
    ok(m.move(at(175,-280),count:3,time:0.21).isEmpty,"locked horizontal gesture cannot open Mission Control")
    _=m.up(center,time:0.24)
    startThree()
    _=m.move(center,count:4,time:0.028)
    ok(m.move(at(0,162),count:4,time:0.08).isEmpty,"extra contact cancels three-finger gesture")
    ok(m.up(center,time:0.12)==[.end],"extra contact does not click")
}
let temporary=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
do {
    try FileManager.default.createDirectory(at:temporary,withIntermediateDirectories:false)
    defer{try? FileManager.default.removeItem(at:temporary)}
    ok(TouchOptions.load(in:temporary)==TouchOptions(),"clean defaults")
    try "mouse\n".write(to:temporary.appendingPathComponent("touch-mode.info"),atomically:true,encoding:.utf8)
    ok(TouchOptions.load(in:temporary).mode == .mouse,"1.3 preference migration")
    for mode in TouchOptions.Mode.allCases {
        var sample=TouchOptions()
        sample.mode=mode;sample.delay = .long;sample.overview=false;sample.windowButtons=false
        sample.restorePointer=false;sample.momentum=false;sample.holdHint=false;sample.scrollPercent=135
        try sample.save(in:temporary)
        ok(TouchOptions.load(in:temporary)==sample,"mode and all touch toggles survive relaunch")
    }
    var outOfRange=TouchOptions()
    outOfRange.scrollPercent=0
    try outOfRange.save(in:temporary)
    ok(TouchOptions.load(in:temporary).scrollMultiplier==0.5,"minimum scroll gain")
    outOfRange.scrollPercent=Int.max
    try outOfRange.save(in:temporary)
    ok(TouchOptions.load(in:temporary).scrollMultiplier==1.75,"maximum scroll gain")
}catch{print("Settings round-trip failed");exit(1)}
print("Passed \(checks) gesture checks at matched, touch-reference and manual sizes")
