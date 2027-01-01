import Foundation
import CoreGraphics

private final class HostedSink:MacKeyboardTarget {
    var openCount=0, dismissed=0, attempts=0
    var presses=[(UInt16,UInt16)]()
    var callbacks=[()->Void]()
    var usesMacKeyboard=true
    var showing=true
    func begin(x:UInt16,y:UInt16,reply:@escaping(Bool)->Void){openCount+=1;reply(true)}
    func insert(_ text:String,reply:@escaping (Bool)->Void){attempts+=1;reply(true)}
    func dismiss(){dismissed+=1}
    func beginKeyboard(x:UInt16,y:UInt16,finished:@escaping()->Void){callbacks.append(finished)}
    func coversKey(x:UInt16,y:UInt16)->Bool {showing && y>=32000}
    func pressKey(x:UInt16,y:UInt16){presses.append((x,y))}
}
@main enum MobileChecks {
    static func check(_ ok:@autoclosure ()->Bool, _ detail:String, _ line:UInt=#line) {
        guard ok() else{print("FAIL \(line) \(detail)");exit(1)}
    }
    static func main(){
        guard let lex=PadPinyin(url:URL(fileURLWithPath:CommandLine.arguments[1])) else{exit(2)}
        check(PadPinyin(url:nil)==nil,"no layout fallback to a missing dictionary")
        let phrases=["n":"你","nih":"你好","niha":"你好","nihao":"你好","zhongguo":"中国","xi'an":"西安","xian":"先","nv":"女","lvse":"绿色",
                     "wuxianlianjie":"无线连接","woaini":"我爱你","woyaoshuruzhongwen":"我要输入中文",
                     "woaibeijingtiananmen":"我爱北京天安门","jintiantianqihenhao":"今天天气很好",
                     "nihaoshijie":"你好世界","nh":"你好","wx":"微信","weixinshurufa":"微信输入法",
                     "xiaomipingban":"小米平板","xiexie":"谢谢","zhonghuarenmingongheguo":"中华人民共和国",
                     "shurufa":"输入法","64426":"你好","94664486":"中国","wuxianfuping":"无线副屏",
                     "zhongwenshurufa":"中文输入法","nihaoma":"你好吗","shoudao":"收到"]
        for (code,word) in phrases {
            let a=lex.candidates(code)
            check(a.first?.text==word && a.first?.used==code.count,"rank \(code) \(a.first?.text ?? "none")")
            check(Set(a.map{$0.text}).count==a.count,"duplicate")
            check(a.allSatisfy{$0.used>0 && $0.used<=code.count},"prefix lengths")
        }
        for bad in ["","'","''","abc''d","a3"," ","NI","🙂","\n","\u{0}",String(repeating:"x",count:49)]{
            check(lex.candidates(bad).isEmpty,"reject malformed input")
        }
        print("PASS \(phrases.count) words/sentences, initials, nine-key, apostrophes and invalid queries")
        var c=PadComposition(lexicon:lex)
        func type(_ raw:String){
            for ch in raw{check(c.apply(.character(String(ch))) == .paint,"no early write")}
        }
        type("nihao")
        check(c.reading=="ni'hao","reading")
        guard let index=c.choices.firstIndex(where:{$0.text=="你"}) else{exit(3)}
        check(c.apply(.choose(index)) == .edit(.text("你")) && c.raw=="hao","commit prefix immediately")
        check(c.apply(.space) == .edit(.text("好")) && c.raw.isEmpty,"space accepts rest")
        check(c.apply(.character("，")) == .edit(.text("，")),"punctuation")
        _=c.apply(.language);_=c.apply(.shift)
        check(c.apply(.character("p")) == .edit(.text("P")),"shift once")
        check(c.apply(.character("a")) == .edit(.text("a")),"direct Latin")
        _=c.apply(.emoji)
        let family="👨‍👩‍👧‍👦"
        check(c.apply(.character(family)) == .edit(.text(family)),"joined emoji")
        check(c.apply(.erase) == .edit(.erase),"delete in Mac field")
        check(c.apply(.left) == .edit(.left) && c.apply(.right) == .edit(.right),"real cursor commands")
        _=c.apply(.letters);_=c.apply(.language)
        type("ni")
        check(c.apply(.erase) == .paint && c.raw=="n","delete uncommitted spelling first")
        check(c.apply(.enter) == .edit(.text("n")) && c.raw.isEmpty,"spelling never submits a form")
        check(c.apply(.enter) == .edit(.enter) && c.apply(.cancel) == .cancel,"explicit return, hide")
        c=PadComposition(lexicon:lex,layout:.nine)
        type("64426");check(c.apply(.space) == .edit(.text("你好")),"nine-key")
        c=PadComposition(lexicon:lex);_=c.apply(.language)
        _=c.apply(.shift,time:0);_=c.apply(.shift,time:0.27)
        for _ in 0..<1500 {check(c.apply(.character("a")) == .edit(.text("A")),"no session draft limit")}
        check(c.apply(.character(String(repeating:"🙂",count:513))) == .paint && !c.warning.isEmpty,"single edit limit")
        print("PASS direct input, repeated edits, spelling, Shift, emoji, cursor and explicit Return")
        c=PadComposition(lexicon:lex)
        type("nihao")
        check(c.choices.prefix(2).map{$0.text}==["你好","👋"],"emoji follows exact word")
        check(c.apply(.choose(1)) == .edit(.text("👋")) && c.raw.isEmpty,"emoji committed")
        type("xiaomi");check(c.apply(.space) == .edit(.text("小米")),"selection")
        check(c.suggestions.first=="平板","local continuation")
        guard let next=PadKeyGrid(c,height:375).faces.first(where:{$0.label=="平板"}) else{exit(3)}
        check(c.apply(next.key) == .edit(.text("平板")),"suggestion committed")
        type("xiaomi");_=c.apply(.space)
        _=c.apply(.left);check(c.suggestions.isEmpty,"cursor clears context")
        print("PASS offline emoji, context suggestions and selection")
        var cells=0, surfaces=0,rows=0
        var states=[PadComposition]()
        for layout in PadKeyboardLayout.allCases {
            var s=PadComposition(lexicon:lex, layout:layout)
            states.append(s)
            let sequence=layout == .nine ? "744":"shi"
            for ch in sequence{_=s.apply(.character(String(ch)))}
            states.append(s)
            _=s.apply(.expand); states.append(s)
            for _ in 0..<3{_=s.apply(.next);states.append(s)}
            for action:PadKey in [.letters,.numbers,.symbols,.emoji,.moreEmoji,.language,.shift]{
                _=s.apply(action);states.append(s)
            }
        }
        for point:UInt16 in [0,9380,25000,32125,32767,32768,33332,44444,55555,65535]{
            let dock=PadKeyboardDock(tapY:point)
            check(!dock.covers(10000,point) && dock.height<=375,"keyboard obscures tap")
            let coveredRows=dock.usbRows
            for line in 0...65535{
                let y=UInt16(line)
                check(coveredRows.contains(y)==dock.covers(10000,y),"mismatch between keyboard and USB coverage at \(line)")
            }
            check(dock.top>=0 && dock.top+dock.height<=720.01,"inside display")
            for s in states {
                let grid=PadKeyGrid(s,height:dock.height)
                surfaces+=1
                for (i,k) in grid.faces.enumerated() {
                    let r=k.rect
                    check(r.width>=48 && r.height>=48,"small key \(k.label) \(r)")
                    check(r.minX>=0 && r.maxX<=1152 && r.minY>=0 && r.maxY<=dock.height+0.001,"out of screen \(k.label) \(r)")
                    for other in grid.faces.dropFirst(i+1) {
                        let b=r.intersection(other.rect)
                        check(b.isNull || b.width*b.height < 0.0001,"overlap \(k.label) with \(other.label)")
                    }
                    let x=UInt16((r.midX/1152*65535).rounded())
                    let y=UInt16(((r.midY+dock.top)/720*65535).rounded())
                    check(grid.hit(dock.position(x,y))?.key==k.key,"finger lookup \(k.label)")
                    cells+=1
                }
                for offset:CGFloat in [-1393,1393] {
                    let screen=CGRect(x:offset,y:-202,width:1393,height:871)
                    let f=dock.panelFrame(screen:screen)
                    check(abs(f.minX-screen.minX)<0.001 && f.minY>=screen.minY-0.01 && f.maxY<=screen.maxY+0.01,"origin")
                    rows+=1
                }
            }
        }
        let keys=PadKeyGrid(PadComposition(lexicon:lex),height:375).faces
        for ch in "qwertyuiopasdfghjklzxcvbnm"{
            check(keys.filter{$0.key == .character(String(ch))}.count==("gv".contains(ch) ? 2:1),"count for \(ch)")
        }
        print("PASS \(surfaces) board states, \(cells) 48dp center hits, \(rows) left/right layouts, split G/V")
        runTransport()
        runReserved()
    }
    static func runReserved(){
        let sink=HostedSink(),q=DispatchQueue(label:"local.test.keyboard.usb")
        var replies=[Data]()
        let session=PadTextSession(target:sink,queue:q){replies.append($0)}
        func packet(_ id:UInt8,_ token:UInt8,_ y:UInt8=191)->Data{
            Data([0,0,0,id,0x44,0,y,0,0,0,0,token])
        }
        q.sync{
            session.handle(7,Data(packet(1,1,10).prefix(8)))
            session.updateUSBRegion(24576...65534)
            check(replies.last==Data([136,0,0,0,8,0,0,0,1,96,0,255,254]),"lease encoding")
            session.handle(11,packet(2,1))
            session.handle(11,packet(2,1))
            session.handle(11,packet(3,1,15))
            session.handle(11,packet(4,77))
            check(sink.presses.count==1 && sink.callbacks.count==1,"ignore duplicate, outside, stale")
            session.handle(7,Data(packet(5,1,10).prefix(8)))
            session.handle(11,packet(6,1))
            session.handle(11,packet(7,5))
            check(sink.presses.count==2 && sink.callbacks.count==2,"preserve new keyboard only")
            session.updateUSBRegion(nil)
            check(replies.last==Data([136,0,0,0,8,0,0,0,0,0,0,0,0]),"lease removal")
            session.stop()
            session.handle(11,packet(8,5))
            check(sink.presses.count==2 && sink.openCount==0,"no keyboard after stop")
        }
        print("PASS 655360 USB rows, session-bound keyboard taps, old tickets, duplicate and detached contacts")
    }
    static func runTransport(){
        let sink=HostedSink()
        let queue=DispatchQueue(label:"local.test.hosted")
        var replies=[Data]()
        let session=PadTextSession(target:sink,queue:queue){replies.append($0)}
        func request(_ id:UInt8,_ y:UInt8)->Data{Data([0,0,0,id,0x45,0,y,0])}
        func finger(_ phase:UInt8,_ y:UInt8)->Data{Data([phase,0,1,0x45,0,y,0])}
        queue.sync{
            session.handle(7,request(1,20))
            check(sink.callbacks.count==1 && sink.openCount==0,"suppress Android IME")
            check(session.consumeContact(finger(0,200)),"capture contact")
            check(session.consumeContact(finger(1,10)),"drag cannot escape")
            check(session.consumeContact(finger(2,10)),"release cannot escape")
            check(!session.consumeContact(finger(2,10)),"no orphan release capture")
            var tap=LANFingerTap()
            tap.touch(finger(0,200),now:20)
            tap.touch(finger(2,201),now:20.06)
            let message=request(2,201)
            guard let press=tap.take(message,now:20.07) else{exit(4)}
            session.handle(7,message,press:press)
            session.handle(7,message)
            session.handle(7,request(1,190))
            check(sink.presses.count==1 && sink.presses.first?.1==51200,"no replay, prefer press")
            session.handle(8,Data([0,0,0,1,65]))
            session.handle(9,Data([0,0,0,1]))
            session.handle(7,request(3,200))
            check(sink.presses.count==2 && sink.attempts==0,"reject Android commit")
            check(!session.consumeContact(finger(0,12)),"outside goes to desktop")
            session.handle(7,request(4,30))
            sink.callbacks[0]()
        }
        queue.sync{
            session.handle(7,request(5,198))
            check(sink.presses.count==3 && sink.callbacks.count==2,"old callback cannot close next session")
            check(replies.allSatisfy{$0.count==10 && $0.first==0x87 && $0.last==0},"hide-only control")
            session.stop();session.handle(7,request(6,16))
            check(sink.callbacks.count==2,"closed link")
        }
        print("PASS verified LAN touch capture, USB tap path, no IME requests, replay, stale callbacks and disconnect")
    }
}
