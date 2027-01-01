import Foundation

private final class Sink:LANTextTarget {
    var open:[(Bool)->Void]=[]
    var insertResults:[(Bool)->Void]=[]
    var edits:[String]=[]
    var dismissed=0
    func begin(x:UInt16,y:UInt16,reply:@escaping (Bool)->Void) {
        precondition(x==0x1357 && y==0x2468)
        open.append(reply)
    }
    func insert(_ text:String,reply:@escaping (Bool)->Void){
        edits.append(text)
        insertResults.append(reply)
    }
    func dismiss(){dismissed+=1}
}

private final class DirectSink:PadDirectTarget {
    var commands=[PadEdit]()
    func begin(x:UInt16,y:UInt16,reply:@escaping (Bool)->Void){reply(true)}
    func insert(_ text:String,reply:@escaping (Bool)->Void){fatalError("no legacy commit in direct mode")}
    func directEdit(_ edit:PadEdit,reply:@escaping(Bool)->Void){commands.append(edit);reply(true)}
    func dismiss(){}
}

@main struct Checks {
    static func main() {
        var recovery=LANRecovery()
        precondition(!recovery.canStart(at:1))
        precondition(recovery.delay(at:10)==0.42)
        recovery.didRender(at:11)
        precondition(recovery.delay(at:12)==0.85)
        precondition(recovery.until==55)
        precondition(recovery.canStart(at:54.999) && !recovery.canStart(at:55))
        precondition(recovery.delay(at:54)==nil && recovery.delay(at:56)==nil)
        recovery.didRender(at:56)
        precondition(recovery.delay(at:64)==0.42 && recovery.attempts==1)
        var t:Double=65
        while let interval=recovery.delay(at:t){
            precondition(interval>=0.42 && interval<=2.8 && recovery.attempts<=20)
            t+=interval
        }
        precondition(t<109 && recovery.attempts>12)
        print("PASS repeated loss, backoff, deadline and budget reset after stable stream")
        let message="你好，Pad 👨‍👩‍👧‍👦\n日本語"
        precondition(LANTextWire.validText(Data(message.utf8))==message)
        for bad in [Data(),Data([0xff]),Data([27]),Data([13]),Data([0]),Data([9]),Data(repeating:65,count:1025),Data(repeating:65,count:4097)]{
            precondition(LANTextWire.validText(bad)==nil)
        }
        precondition(LANTextWire.validText(Data(String(repeating:"😊",count:512).utf8)) != nil)
        precondition(LANTextWire.validText(Data(String(repeating:"😊",count:513).utf8)) == nil)
        var tap=LANFingerTap()
        let xy=Data([0x13,0x57,0x24,0x68])
        let request=Data([0,0,0,1])+xy
        let other=Data([0,0,0,2])+xy
        let commit=request.prefix(4)+Data(message.utf8)
        let down=Data([0,0,1])+xy,up=Data([2,0,1])+xy
        tap.touch(down,now:2)
        tap.touch(up,now:2.05)
        precondition(tap.take(request,now:2.06)?.0==0x1357)
        precondition(tap.take(request,now:2.07)==nil)
        let lift=Data([0x13,0x5f,0x24,0x9c])
        let drifted=Data(request.prefix(4))+lift
        tap.touch(down,now:2.1)
        tap.touch(Data([2,0,1])+lift,now:2.16)
        guard let press=tap.take(drifted,now:2.17) else{preconditionFailure()}
        precondition(press.0==0x1357 && press.1==0x2468)
        tap.touch(down,now:2.2)
        tap.touch(Data([2,0,1])+lift,now:2.25)
        precondition(tap.take(request,now:2.26)==nil)
        precondition(tap.take(drifted,now:2.27)==nil)
        for bad in [Data([1,0,2])+xy,Data([1,0,1,0,0,0,0]),Data([3,0,1])+xy]{
            tap.touch(down,now:3)
            tap.touch(bad,now:3.04)
            tap.touch(up,now:3.06)
            precondition(tap.take(request,now:3.06)==nil)
        }
        tap.touch(down,now:4)
        tap.touch(up,now:4.05)
        precondition(tap.take(request,now:4.7)==nil)
        precondition(LANTextWire.reply(0x12345678,.inserted)==Data([0x87,0,0,0,5,0x12,0x34,0x56,0x78,2]))
        print("PASS UTF-8, Chinese, emoji, bounds, malformed input, one matching finger release per request")

        let q=DispatchQueue(label:"test.padside.ime")
        let sink=Sink()
        var sent:[Data]=[]
        let session=PadTextSession(target:sink,queue:q){sent.append($0)}
        q.sync{
            session.handle(8,commit)
            session.handle(7,other)
            session.handle(7,drifted,press:press)
            session.handle(8,commit)
            sink.open[0](true)
            sink.open[1](true)
        }
        q.sync{
            precondition(sent==[LANTextWire.reply(1,.open)] && sink.edits.isEmpty)
            session.handle(8,other)
            session.handle(8,commit)
            session.handle(8,commit)
            precondition(sink.edits==[message])
            sink.insertResults[0](true)
        }
        q.sync{
            precondition(sent.last==LANTextWire.reply(1,.inserted))
            session.handle(8,commit)
            session.handle(7,other)
            session.handle(9,Data(other.prefix(4)))
            sink.open.last?(true)
        }
        q.sync{
            precondition(sent.count==2 && sink.edits==[message])
            session.handle(7,request)
            session.newTouch()
            sink.open.last?(true)
        }
        q.sync{
            precondition(sent.last==LANTextWire.reply(1,.hide))
            session.handle(7,other)
            sink.open.last?(true)
        }
        q.sync{
            session.handle(8,Data(other.prefix(4))+Data([0]))
            precondition(sent.last==LANTextWire.reply(2,.failed))
            session.handle(7,request)
            session.stop()
            sink.open.last?(true)
            session.handle(8,commit)
        }
        q.sync{precondition(sent.count==5 && sink.edits==[message])}
        print("PASS no stale, early, duplicate or cancelled insert, closed session ignores late reply")
        let direct=DirectSink()
        var reply=[Data]()
        let live=PadTextSession(target:direct,queue:q){reply.append($0)}
        func command(_ serial:UInt8,_ code:UInt8,_ text:String="")->Data{
            Data([0,0,0,1,0,0,0,serial,code])+Data(text.utf8)
        }
        q.sync{
            live.handle(13,command(1,0,"early"))
            live.handle(7,request)
            live.handle(13,command(1,0,"unconfirmed"))
        }
        q.sync{
            precondition(reply==[LANTextWire.reply(1,.direct)] && direct.commands.isEmpty)
            live.handle(8,commit)
            live.handle(13,command(1,0,"你好"))
            live.handle(13,command(1,0,"duplicate"))
            live.handle(13,command(2,0,"a"))
            for i:UInt8 in 1...4{live.handle(13,command(i+2,i))}
            precondition(direct.commands==[.text("你好"),.text("a"),.erase,.left,.right,.enter])
            live.handle(13,command(8,0,"gap"))
            live.handle(13,command(7,0,"after"))
            precondition(reply.last==LANTextWire.reply(1,.failed) && direct.commands.count==6)
            live.stop()
        }
        for code:UInt8 in [0,1,2,3,4,5,27,100]{
            precondition(PadEdit.decode(Data([code,10]))==nil)
            precondition(PadEdit.decode(Data([code,255]))==nil)
        }
        print("PASS direct tablet IME guarded text and commands, duplicate, stale, gap and invalid input")

    }
}
