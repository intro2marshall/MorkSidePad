import Foundation
import Darwin

@main enum Checks {
    static func main() {
        var pair=[Int32](repeating:-1,count:2)
        precondition(socketpair(AF_UNIX,SOCK_STREAM,0,&pair)==0)
        precondition(ProofWire.prepare(pair[0]) && ProofWire.prepare(pair[1]))
        precondition(ProofWire.take(pair[0])==[])
        for v in UInt8.min...UInt8.max{
            precondition((ProofCommand(rawValue:v) != nil)==(v<=3))
            precondition((ProofSignal(rawValue:v) != nil)==(v<=8))
            precondition(ProofSignal(rawValue:v)?.step==((1...4).contains(v) ? Int(v)-1:nil))
        }
        for command in [ProofCommand.wait,.accept,.hide,.stop]{
            precondition(ProofWire.write(pair[0],command.rawValue))
        }
        precondition(ProofWire.take(pair[1])==[0,1,2,3])
        precondition(ProofWire.write(pair[1],ProofSignal.obscured.rawValue))
        precondition(ProofWire.take(pair[0])==[ProofSignal.obscured.rawValue])
        Darwin.close(pair[1])
        precondition(ProofWire.take(pair[0])==nil && !ProofWire.write(pair[0],0))
        Darwin.close(pair[0])
        print("PASS private proof socket pair, ordered status bytes, all command values, peer closure")
        var p=TouchProof()
        let a=TouchProof.marks[0],b=TouchProof.marks[1]
        func testTap(_ t:CGPoint){p.receive([t],began:true);p.receive([])}
        testTap(b)
        precondition(p.step==0)
        p.receive([a],began:true);p.receive([],cancelled:true)
        precondition(p.step==0)
        p.receive([a]);p.receive([])
        precondition(p.step==0)
        testTap(a);testTap(a)
        precondition(p.step==1)
        testTap(b)
        precondition(p.step==2)
        func hands(_ x:CGFloat)->[CGPoint]{[CGPoint(x:0.5-x,y:0.5),CGPoint(x:0.5+x,y:0.5)]}
        p.receive(hands(0.05),began:true);p.receive(hands(0.055));p.receive([])
        precondition(!p.complete)
        p.receive(hands(0.05),began:true);p.receive(hands(0.13));p.receive([],cancelled:true)
        precondition(!p.complete)
        p.receive(hands(0.05),began:true);p.receive(hands(0.25));p.receive([])
        precondition(!p.complete)
        p.receive(hands(0.05),began:true);p.receive(hands(0.09));p.receive(hands(0.13));p.receive([])
        precondition(p.complete && p.peak==2)
        print("PASS proof requires two correct direct press sequences and centered two-finger motion")
        let bytes=try! Data(contentsOf:URL(fileURLWithPath:"src/tablet/res/raw/padside_touch.bin"))
        func testIdentity(_ page:Int?,_ usage:Int?,_ transport:String?,_ data:Data?)->Bool{
            DigitizerIdentity(page:page,usage:usage,transport:transport,descriptor:data).matches(bytes)
        }
        precondition(testIdentity(13,4,"Bluetooth",bytes))
        precondition(!testIdentity(13,4,"BluetoothLowEnergy",bytes))
        precondition(!testIdentity(13,4,"USB",bytes))
        precondition(!testIdentity(13,4,nil,bytes))
        precondition(!testIdentity(13,4,"Bluetooth",nil))
        precondition(!testIdentity(13,4,"Bluetooth",bytes.dropLast()))
        precondition(!testIdentity(1,4,"Bluetooth",bytes))
        precondition(!testIdentity(13,5,"Bluetooth",bytes))
        if ProcessInfo.processInfo.environment["MORK_OFFLINE"]=="1" {
            print("PASS synthetic digitizer identity and exclusion")
        } else {
            let watch=TouchAttachment(descriptor:Data("not-a-hid-descriptor".utf8),target:UUID().uuidString)
            for _ in 0..<8 {
                precondition(watch.arm());precondition(watch.read() == .pending);watch.stop()
            }
            print("PASS device exclusion and real IOKit observer startup/shutdown (no binding)")
        }
        for i:UInt8 in 0...255 {
            if let reply=PadReply(i) {
                precondition([0,1,2,4].contains(i>>4) && (i&15)<11)
                precondition((reply.error != nil)==(reply.state>=4))
            }else{
                precondition(![0,1,2,4].contains(i>>4) || (i&15)>10)
            }
        }
        precondition(!TouchAttachment.peerMatches("12:34:56:78:00:00",String(repeating:"0",count:64)))
        precondition(!TouchAttachment.peerMatches(nil,""))
        precondition(!TouchAttachment.peerMatches("not an address",""))
        let pipe=TouchPipe()!
        let ticket=String(repeating:"a",count:32)
        let done=DispatchSemaphore(value:0)
        DispatchQueue.global().async{
            for attempt in ["b",ticket]{
                let fd=socket(AF_INET,SOCK_STREAM,0)
                var a=sockaddr_in()
                a.sin_family=sa_family_t(AF_INET)
                a.sin_addr.s_addr=inet_addr("127.0.0.1")
                a.sin_port=pipe.port.bigEndian
                let connected=withUnsafePointer(to:&a){ptr in
                    ptr.withMemoryRebound(to:sockaddr.self,capacity:1){connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))}
                }
                precondition(connected==0)
                let data=Array(("PS22"+attempt).utf8)
                precondition(send(fd,data,data.count,0)==data.count)
                if attempt==ticket{
                    for c:UInt8 in [0,1,4,2]{
                        var word:UInt8=0
                        precondition(recv(fd,&word,1,0)==1 && c==word)
                        var response=(word<<4)|3
                        precondition(send(fd,&response,1,0)==1)
                    }
                }
                Darwin.close(fd)
            }
            done.signal()
        }
        precondition(pipe.accept(ticket,keepGoing:{true}))
        precondition(pipe.exchange(.waiting,restore:Array(repeating:0,count:32))==nil)
        for c:ContactStage in [.waiting,.test,.hold,.live] {
            let response=pipe.exchange(c)
            precondition(response?.stage==c && response?.state==3)
        }
        precondition(done.wait(timeout:.now()+2) == .success)
        precondition(pipe.exchange(.live)==nil)
        print("PASS handshake, all 256 reply bytes, rejection of wrong session and peer hangup")
    }
}
