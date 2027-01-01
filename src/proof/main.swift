import AppKit
import Foundation
import Darwin

// A one-shot readback has no window and never creates an input service.
if CommandLine.arguments.dropFirst().first=="--airplay-touch" {
    exit(AirDisplay.verify(Array(CommandLine.arguments.dropFirst())) ? 0:1)
}

// The parent connects an inherited, local socket. Start no UI if opened
// alone. Exit on EOF, on lost heartbeat or on any display change.
let fd=STDIN_FILENO
func finish(_ status:ProofSignal)->Never {
    _=ProofWire.write(fd,status.rawValue)
    exit(0)
}
let monitorOnly=CommandLine.arguments.count==6 && CommandLine.arguments.last=="--monitor-bound-display"
guard #available(macOS 27.0,*),ProofWire.prepare(fd),
      CommandLine.arguments.count==(monitorOnly ? 6:5),let target=PadTarget(),
      String(target.id)==CommandLine.arguments[1],
      target.uuid==CommandLine.arguments[2],
      String(Int(target.bounds.width))==CommandLine.arguments[3],
      String(Int(target.bounds.height))==CommandLine.arguments[4] else{exit(1)}
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
@Sendable func canReceiveTouch(_ screen:NSScreen)->Bool {
    guard #available(macOS 27.0,*) else{return false}
    return screen.touchCapabilities.contains(.multiTouch)
}
guard let screen=target.screen,canReceiveTouch(screen) else{finish(.unavailable)}
var step=0,started=false,hidden=monitorOnly
let began=ProcessInfo.processInfo.systemUptime
var inputTime=began
var panel:ProofPanel?=monitorOnly ? nil:ProofPanel(screen:screen){value in
    guard started,!hidden,value==step+1,let state=ProofSignal(rawValue:UInt8(value+1)),state.step==value,
          ProofWire.write(fd,state.rawValue) else{finish(.failed)}
    step=value
}
func pulse(){
    let now=ProcessInfo.processInfo.systemUptime
    guard let input=ProofWire.take(fd),now-inputTime<1.35,
          let current=target.screen,canReceiveTouch(current) else{finish(.failed)}
    for b in input {
        guard let cmd=ProofCommand(rawValue:b) else{finish(.failed)}
        inputTime=now
        switch cmd {
        case .stop:exit(0)
        case .wait:guard !started,!hidden else{finish(.failed)}
        case .accept:
            guard !hidden else{finish(.failed)}
            if !started{started=true;panel?.confirm()}
        case .hide:
            guard monitorOnly || (started && step==3) else{finish(.failed)}
            if !hidden{panel?.close();panel=nil;hidden=true}
        }
    }
    if !hidden && panel?.visible(on:current) != true {
        if !started && now-began<1.5 {return}
        finish(.obscured)
    }
    if !input.isEmpty {
        let state=hidden ? ProofSignal.active.rawValue : UInt8(step+1)
        if !ProofWire.write(fd,state){exit(0)}
    }
}
let timer=Timer(timeInterval:0.056,repeats:true){_ in pulse()}
RunLoop.main.add(timer,forMode:.common)
app.run()
