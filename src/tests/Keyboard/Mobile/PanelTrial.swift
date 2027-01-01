#if LIVE_BOARD
import AppKit
import QuartzCore

/// Optional bench for the already connected padside display. No edits, focus
/// changes, activation, system mouse events or connections to the production app.
/// Render through the same grid, composer, surface and finger-ticket state machine.
final class PanelTrial:MacKeyboardTarget {
    let display:CGDirectDisplayID
    let desk:CGRect
    let dictionary:URL
    var committed=""
    let before:pid_t?
    let surface=PadKeyboardSurface()
    var usesMacKeyboard:Bool {true}
    var model:PadComposition?
    let dock=PadKeyboardDock(tapY:12500)
    var ticket:UInt32=0
    var captured=false
    var completed=false
    var responder:(()->Void)?
    var start=0.0
    var base=0.0
    var finger=LANFingerTap()
    var run=0
    var opening=true
    let count:Int
    var controls=0
    private var timer:Timer?
    lazy var session=PadTextSession(target:self,queue:.main){ [weak self] packet in
        precondition(packet.first==0x87 && packet.last==0)
        self?.controls+=1
    }
    init(display:CGDirectDisplayID,dictionary:URL,count:Int){
        self.display=display;self.desk=CGDisplayBounds(display);self.dictionary=dictionary
        self.count=count
        before=NSWorkspace.shared.frontmostApplication?.processIdentifier
    }
    func begin(x:UInt16,y:UInt16,reply:@escaping (Bool)->Void){fatalError("unexpected IME request")}
    func insert(_ text:String,reply:@escaping (Bool)->Void){fatalError("trial may not write")}
    func dismiss(){
        surface.hide();responder=nil;model=nil
    }
    func coversKey(x:UInt16,y:UInt16)->Bool {surface.covers(x:x,y:y)}
    func pressKey(x:UInt16,y:UInt16){surface.tap(x:x,y:y)}
    func valid()->Bool {
        CGDisplayIsActive(display) != 0 && CGDisplayIsAsleep(display)==0 &&
        CGDisplayIsInMirrorSet(display)==0 && CGDisplayBounds(display)==desk &&
        before==NSWorkspace.shared.frontmostApplication?.processIdentifier
    }
    func beginKeyboard(x:UInt16,y:UInt16,finished:@escaping()->Void){
        guard valid(),let lex=PadPinyin(url:dictionary) else{abortTest();return}
        responder=finished
        let initial=PadComposition(lexicon:lex)
        model=initial
        let visible=surface.present(id:UInt64(ticket),display:display,bounds:desk,dock:dock,model:initial){[weak self] effect in
            guard let self else{return}
            switch effect {
            case .edit(.text(let chunk)):
                committed+=chunk
                let text=committed
                guard text.count>=5 else{return}
                guard text=="你好，副屏" else{abortTest();return}
                completed=true
                PadKeyboardMetrics.log(["event":"verify","t":PadKeyboardMetrics.tick(),"mib":PadKeyboardMetrics.mib()-base,
                                        "original_focus":valid(),"run":run,"controls":controls,"ok":true])
                responder?()
            case .paint:break
            case .edit,.cancel:abortTest()
            }
        }
        guard visible,valid() else{abortTest();return}
        CATransaction.flush()
        let t=PadKeyboardMetrics.tick()
        PadKeyboardMetrics.log(["event":"frame","t":t,"frame_ms":t-start,"mib":PadKeyboardMetrics.mib()-base,"run":run])
        opening=false
    }
    func emit(_ x:UInt16,_ y:UInt16){
        var pos=Data()
        pos.append(UInt8(x>>8));pos.append(UInt8(x&255));pos.append(UInt8(y>>8));pos.append(UInt8(y&255))
        ticket &+= 1
        var id=ticket.bigEndian
        let msg=withUnsafeBytes(of:&id){Data($0)}+pos
        let now=ProcessInfo.processInfo.systemUptime
        for phase:UInt8 in [0,2]{
            let sample=Data([phase,0,1])+pos
            finger.touch(sample,now:now)
            precondition(session.consumeContact(sample) == !opening)
        }
        guard let press=finger.take(msg,now:now) else{abortTest();return}
        session.handle(7,msg,press:press)
    }
    func fire(_ key:PadKey){
        guard valid(),var state=model else{abortTest();return}
        let grid=PadKeyGrid(state,height:dock.height)
        guard let face=grid.faces.first(where:{$0.key==key}) else{abortTest();return}
        emit(UInt16((face.rect.midX/1152*65535).rounded()),
             UInt16(((face.rect.midY+dock.top)/720*65535).rounded()))
        _=state.apply(key);model=state
    }
    func abortTest(){
        session.stop()
        PadKeyboardMetrics.log(["event":"cancel","valid":valid(),"active":completed])
        DispatchQueue.main.asyncAfter(deadline:.now()+0.08){exit(3)}
    }
    func startTrial(){
        guard valid() else{abortTest();return}
        timer=Timer.scheduledTimer(withTimeInterval:0.080,repeats:true){ [weak self] t in
            guard let self else{t.invalidate();return}
            if !valid(){t.invalidate();abortTest()}
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+12){[weak self] in self?.abortTest()}
        startRound()
    }
    func startRound(){
        guard valid() else{abortTest();return}
        committed="";completed=false
        opening=true
        base=PadKeyboardMetrics.mib()
        start=PadKeyboardMetrics.tick()
        emit(30000,12500)
        var steps=Array("nihao").map{PadKey.character(String($0))}
        steps += [.choose(0),.character("，")]
        steps += Array("fuping").map{PadKey.character(String($0))}
        steps += [.choose(0)]
        var delay=0.17
        for (i,key) in steps.enumerated(){
            delay += (i==5 && run==0) ? 1.68 : (run==0 ? 0.114:0.044)
            DispatchQueue.main.asyncAfter(deadline:.now()+delay){[weak self] in
                guard let self else{return}
                fire(key)
                if i==4 && run==0{
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.12){
                        PadKeyboardMetrics.log(["event":"sample","t":PadKeyboardMetrics.tick()])
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+delay+0.30){[weak self] in
            guard let self else{return}
            guard completed && valid() else{abortTest();return}
            PadKeyboardMetrics.log(["event":"closed","t":PadKeyboardMetrics.tick(),"mib":PadKeyboardMetrics.mib()-base,
                                    "run":run,"hidden":surface.coverage==nil])
            run+=1
            if run<count {startRound()} else {
                session.stop()
                timer?.invalidate()
                DispatchQueue.main.asyncAfter(deadline:.now()+0.08){exit(0)}
            }
        }
    }
}

@main struct PanelMain {
    static func main(){
        guard CommandLine.arguments.count==4,CommandLine.arguments[2]=="--existing-pad-only",
              let count=Int(CommandLine.arguments[3]), (1...4).contains(count) else{exit(2)}
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        var ids=[CGDirectDisplayID](repeating:0,count:16)
        var n:UInt32=0
        guard CGGetActiveDisplayList(16,&ids,&n) == .success else{exit(2)}
        let pads=ids.prefix(Int(n)).filter{id in
            id != CGMainDisplayID() && CGDisplayVendorNumber(id)==0x4d45 && CGDisplayModelNumber(id)==0x0606 &&
            CGDisplaySerialNumber(id)==0x06060307 && CGDisplayIsInMirrorSet(id)==0 && CGDisplayIsAsleep(id)==0
        }
        guard pads.count==1, let display=pads.first else{exit(2)}
        let test=PanelTrial(display:display,dictionary:URL(fileURLWithPath:CommandLine.arguments[1]),count:count)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18){test.startTrial()}
        withExtendedLifetime(test){app.run()}
    }
}
#endif
