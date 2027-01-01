import Foundation
import Darwin

// Build only in the isolated test executable. AudioSession, AudioWire and
// LANAudioChannel are production code. The source and the Pad are fixtures.
enum Trial:CaseIterable {case play, resume, silent, reject, reconfigure, unverified}
private enum Event {case wait, signal, open, probe, muted, accepted, announced, flush, restored}
private final class Trace {
    let trial:Trial
    private let lock=NSLock()
    private var seen=[Event]()
    init(_ trial:Trial){self.trial=trial}
    var events:[Event]{lock.lock();defer{lock.unlock()};return seen}
    func mark(_ e:Event){lock.lock();defer{lock.unlock()};if seen.last != e{seen.append(e)}}
    func accept(_ block:Data)->Bool{
        precondition(block.count==AudioWire.bytes)
        if block.contains(where:{$0 != 0}) {
            precondition(events.contains(.muted) && !events.contains(.restored))
            if !events.contains(.accepted){mark(.accepted)}
        }else if !events.contains(.probe){mark(.probe)}
        return trial != .reject
    }
}
private var trace=Trace(.play)
enum PlaybackScan {static let speakerUID="fixture"}
struct TapFailure:Error {let mayRequireGrant:Bool}
enum TapInterruption:Error {case silence,switchFailed}
final class ProcessTap {
    private var armed=false
    func start(speaker:String)throws {precondition(speaker==PlaybackScan.speakerUID)}
    func canHearSource(whileValid:()->Bool,onWaiting:()->Void)throws->Bool{
        precondition(whileValid())
        if trace.trial == .resume || trace.trial == .silent {onWaiting()}
        if trace.trial == .silent {return false}
        trace.mark(.signal);return true
    }
    func beginForwarding()->Bool{trace.events.last == .probe}
    func take()throws->Data?{
        if trace.trial == .reconfigure {throw TapInterruption.switchFailed}
        if !armed {armed=true;trace.mark(.muted);return Data(repeating:0,count:AudioWire.bytes)}
        usleep(1500)
        return Data(repeating:3,count:AudioWire.bytes)
    }
    var exclusivelyRouted:Bool{armed && trace.trial != .unverified}
    func restoreSpeaker()->Bool{
        if armed {precondition(trace.events.last == .flush);trace.mark(.restored);armed=false}
        return true
    }
    func stop(){precondition(!armed)}
}

enum Receiver:String {
    case touch
    var verified:Bool{true}
    var versionCode:Int?{25}
    static func touchIsFront()->Bool{true}
}
func isTablet()->Bool{true}
private var localPort:UInt16=0
func removeReverse(_ name:String,_ port:UInt16){precondition(port==localPort);localPort=0}
struct Result {let ok:Bool}
func usb(_ command:[String],timeout:Double)->Result{
    if command.first=="reverse" {
        localPort=UInt16(command.last!.split(separator:":").last!)!
    }else{
        precondition(command.first=="shell" && localPort != 0)
        let greeting=Array(("PA01"+command.last!).utf8)
        let port=localPort,events=trace
        DispatchQueue.global().async{
            let fd=socket(AF_INET,SOCK_STREAM,0)
            precondition(fd>=0)
            defer{close(fd)}
            var addr=sockaddr_in()
            addr.sin_len=UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family=sa_family_t(AF_INET)
            addr.sin_addr.s_addr=inet_addr("127.0.0.1");addr.sin_port=port.bigEndian
            let ok=withUnsafePointer(to:&addr){p in p.withMemoryRebound(to:sockaddr.self,capacity:1){
                Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
            }}
            var b:UInt8=0
            precondition(ok==0 && send(fd,greeting,greeting.count,0)==greeting.count)
            precondition(recv(fd,&b,1,0)==1 && b==0x41)
            events.mark(.open);b=0x52
            precondition(send(fd,&b,1,0)==1)
            var block=[UInt8](repeating:0,count:AudioWire.bytes)
            while true {
                let n=recv(fd,&block,AudioWire.bytes,MSG_WAITALL)
                if n==0 {break}
                precondition(n==AudioWire.bytes)
                b=events.accept(Data(block)) ? 0x4b:0
                precondition(send(fd,&b,1,0)==1)
            }
            events.mark(.flush)
        }
    }
    return Result(ok:true)
}
@main enum SessionTests {
    static func wireless()->LANAudioChannel{
        let lane=LANAudioChannel(),events=trace
        lane.attach(queue:DispatchQueue(label:"test.speaker")){[weak lane] packet in
            func ack(_ id:UInt32,_ n:UInt32,_ status:UInt8){
                lane?.receive(Data(LANAudioChannel.frame(12,id,n,Data([status])).dropFirst(5)))
            }
            if packet==LANAudioChannel.capability {ack(0,0,0);return}
            let id=LANTextWire.id(Data(packet.dropFirst(5)))
            switch packet.first {
            case 0x89:events.mark(.open);ack(id,0,1)
            case 0x8a:
                let n=LANTextWire.id(Data(packet.dropFirst(9)))
                ack(id,n,events.accept(Data(packet.suffix(AudioWire.bytes))) ? 2:4)
            case 0x8b:events.mark(.flush);ack(id,0,3)
            default:preconditionFailure()
            }
        }
        return lane
    }
    static func main()throws{
        for wifi in [false,true] {
            for trial in Trial.allCases {
                trace=Trace(trial)
                let lane=wifi ? wireless():nil
                let session=AudioSession(speaker:"fixture",viewer:32100,wireless:lane)
                var failure:AudioIssue?
                do{
                    try session.run(onWaiting:{trace.mark(.wait)}){
                        precondition(trace.events.last == .accepted)
                        trace.mark(.announced);session.cancel()
                    }
                }catch let issue as AudioIssue {failure=issue}
                lane?.close()
                let e=trace.events
                precondition(localPort==0)
                switch trial {
                case .silent:precondition(failure == .silence && e == [.wait])
                case .reject:precondition(failure == .output && e == [.signal,.open,.probe,.flush])
                case .reconfigure:precondition(failure == .unavailable && e == [.signal,.open,.probe,.flush])
                case .unverified:precondition(failure == .unavailable && e == [.signal,.open,.probe,.muted,.flush,.restored])
                case .play,.resume:
                    let prefix:[Event]=trial == .resume ? [.wait]:[]
                    precondition(failure==nil && e == prefix + [.signal,.open,.probe,.muted,.accepted,.announced,.flush,.restored])
                }
            }
        }
        print("PASS 12 offline AudioSession trials across USB loopback and Wi-Fi frames, quiet/resume, reject, rebind, mute proof and flush before release")
    }
}
