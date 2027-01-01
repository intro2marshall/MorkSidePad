// Appended only to the test build of PadKeyboardSurface.swift so this check
// can use its private mounting routine. No screen is selected or shown.
import AppKit

private extension PadKeyboardSurface {
    func invisiblePanel(_ id:UInt64,_ dock:PadKeyboardDock,_ state:PadComposition,
                        action:@escaping (PadComposition.Effect)->Void)->PadKeyboardPanel {
        let rect=CGRect(x:-1152,y:0,width:1152,height:720)
        let hidden=mount(id:id,screen:rect,bounds:rect,dock:dock,model:state,action:action)
        precondition(!hidden.isVisible && !hidden.isKeyWindow && !hidden.canBecomeMain && !hidden.canBecomeKey)
        return hidden
    }
    func face(_ key:PadKey)->CGRect {
        guard let target=view?.grid.faces.first(where:{$0.key==key}) else{fatalError("missing \(key)")}
        return target.rect
    }
    var spelling:String?{view?.model.raw}
    var isVisible:Bool{panel?.isVisible == true}
}

/// A fixture owns both text views. Neither has a window, and no AX/CGEvent
/// access, keyboard subscription, clipboard or desktop interaction is involved.
private final class HiddenTarget:MacKeyboardTarget {
    let surface=PadKeyboardSurface()
    let dict:URL
    let a=NSTextView(frame:CGRect(x:0,y:0,width:500,height:80))
    let b=NSTextView(frame:CGRect(x:0,y:0,width:500,height:80))
    var focused=0,commits=0,stale=0,hiddenReplies=0
    var tapped=0
    var ticket:UInt32=0
    var finger=LANFingerTap()
    var usesMacKeyboard:Bool {true}
    weak var lastPanel:PadKeyboardPanel?
    lazy var session=PadTextSession(target:self,queue:.main){ [weak self] packet in
        precondition(packet.count==10 && packet.first==0x87 && packet.last==0)
        self?.hiddenReplies+=1
    }
    init(_ path:String) {dict=URL(fileURLWithPath:path)}
    func begin(x:UInt16,y:UInt16,reply:@escaping(Bool)->Void){fatalError("Android open")}
    func insert(_ text:String,reply:@escaping(Bool)->Void){fatalError("Android commit")}
    func coversKey(x:UInt16,y:UInt16)->Bool{surface.covers(x:x,y:y)}
    func pressKey(x:UInt16,y:UInt16){surface.tap(x:x,y:y)}
    func dismiss(){surface.hide()}
    func beginKeyboard(x:UInt16,y:UInt16,finished:@escaping()->Void) {
        let pinned=focused
        let model=PadComposition(lexicon:PadPinyin(url:dict)!)
        let dock=PadKeyboardDock(tapY:y)
        lastPanel=surface.invisiblePanel(UInt64(ticket),dock,model){[weak self] action in
            guard let self else{return}
            switch action {
            case .cancel: break
            case .edit(.text(let text)):
                if focused==pinned {
                    let field=pinned==0 ? a:b
                    let range=NSRange(location:field.string.utf16.count,length:0)
                    field.replaceCharacters(in:range,with:text)
                    commits+=1;return
                }else{stale+=1}
            case .edit,.paint: fatalError("unexpected command")
            }
            finished()
        }
    }
    func drain(_ duration:TimeInterval=0.01){
        // A tap and its completion run on consecutive main-queue turns.
        // The first layout of an NSTextView can take longer than one tick.
        var settled=false
        DispatchQueue.main.async{ DispatchQueue.main.async {settled=true} }
        let timeout=Date(timeIntervalSinceNow:2)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:duration))
        while !settled && Date()<timeout {RunLoop.main.run(until:Date(timeIntervalSinceNow:0.003))}
        precondition(settled)
        precondition(!surface.isVisible && a.window==nil && b.window==nil)
    }
    func send(_ x:UInt16,_ y:UInt16,usb:Bool,consume:Bool){
        let pos=Data([UInt8(x>>8),UInt8(x&255),UInt8(y>>8),UInt8(y&255)])
        ticket &+= 1
        var index=ticket.bigEndian
        let payload=withUnsafeBytes(of:&index){Data($0)}+pos
        if usb {
            session.handle(7,payload)
        } else {
            let now=Double(ticket)
            for phase:UInt8 in [0,1,2]{
                let contact=Data([phase,0,1])+pos
                finger.touch(contact,now:now+Double(phase)*0.04)
                precondition(session.consumeContact(contact)==consume)
            }
            let press=finger.take(payload,now:now+0.09)
            precondition(press != nil)
            session.handle(7,payload,press:press)
        }
        tapped+=1
    }
    func open(_ y:UInt16=9000,usb:Bool=false){
        send(32000,y,usb:usb,consume:false)
        drain()
        precondition(surface.coverage != nil && surface.spelling=="" && lastPanel != nil)
    }
    func key(_ k:PadKey,usb:Bool=false,flush:Bool=true) {
        let face=surface.face(k)
        let x=UInt16((face.midX/1152*65535).rounded())
        let y=UInt16(((face.midY+surface.coverage!.dock.top)/720*65535).rounded())
        send(x,y,usb:usb,consume:true)
        if flush {drain()}
    }
    func spell(_ s:String,usb:Bool=false){for c in s{key(.character(String(c)),usb:usb)}}
    func verify(){
        open()
        spell("nihao")
        precondition(a.string.isEmpty && b.string.isEmpty && surface.spelling=="nihao")
        key(.choose(0))
        precondition(a.string=="你好" && commits==1 && surface.coverage != nil)
        key(.character("，"))
        spell("fuping")
        precondition(a.string=="你好，" && b.string.isEmpty && surface.spelling=="fuping")
        key(.space)
        precondition(a.string=="你好，副屏" && b.string.isEmpty && commits==3 && surface.coverage != nil)
        key(.cancel)
        focused=1;open(56500,usb:true)
        key(.layout,usb:true);key(.layout,usb:true)
        spell("64426",usb:true)
        key(.space,usb:true,flush:false)
        surface.pointer(nil,native:false){self.dismiss()}
        drain()
        precondition(b.string.isEmpty && commits==3 && surface.coverage==nil)
        open(56500,usb:true)
        key(.layout,usb:true);key(.layout,usb:true)
        spell("64426",usb:true)
        key(.space,usb:true)
        precondition(a.string=="你好，副屏" && b.string=="你好" && commits==4)
        key(.cancel,usb:true)
        open()
        spell("xie")
        focused=0
        key(.space)
        precondition(b.string=="你好" && a.string=="你好，副屏" && stale==1 && commits==4)
        open()
        spell("xie")
        key(.cancel)
        precondition(surface.coverage==nil && commits==4)
        // Enqueue an old removal from a real background thread. Mount a new
        // board before main drains. Its first key must survive.
        open()
        let published=DispatchSemaphore(value:0)
        DispatchQueue.global().async{[surface] in surface.hide();published.signal()}
        precondition(published.wait(timeout:.now()+1) == .success)
        open()
        spell("ni")
        key(.space)
        precondition(surface.spelling=="" && a.string=="你好，副屏你" && commits==5)
        // A second field starts with no pending spelling.
        focused=1;open()
        let point=CGPoint(x:-850,y:600)
        surface.pointer(point,native:true){self.dismiss()}
        key(.character("n"),usb:true)
        drain(0.42)
        precondition(surface.coverage != nil)
        surface.pointer(point,native:true){self.dismiss()}
        drain(0.43)
        precondition(surface.coverage==nil)
        open()
        spell("nihao")
        key(.space,flush:false)
        session.stop()
        drain()
        precondition(commits==5 && a.string=="你好，副屏你" && b.string=="你好")
        precondition(surface.coverage==nil && hiddenReplies>=tapped)
        print("PASS hidden NSPanel + NSTextView: \(tapped) simulated taps, 5 direct writes, duplicate/late/cancel/disconnect dropped")
        print("PASS hidden AppKit lifecycle, foreground fixture swap, stale dismissal, USB pointer grace, mouse takeover")
    }
}

@main private enum HiddenKeyboardIntegration {
    static func main(){
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let fixture=HiddenTarget(CommandLine.arguments[1])
        fixture.verify()
        precondition(!app.windows.contains{$0.isVisible})
    }
}
