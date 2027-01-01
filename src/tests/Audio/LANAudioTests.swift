import Foundation

@main enum LANAudioTests {
    static func ack(_ ticket:UInt32,_ sequence:UInt32,_ code:UInt8)->Data {
        Data(LANAudioChannel.frame(12,ticket,sequence,Data([code])).dropFirst(5))
    }
    static func credits(){
        for (fast,priority,maximum) in [(false,false,5),(true,false,10),(false,true,2),(true,true,4)] {
            var flow=LANVideoCredits()
            precondition(!flow.receipt(0))
            flow.begin()
            for _ in 0..<20 {flow.frame()}
            precondition(!flow.full(priority:priority,fast:fast))
            flow.begin()
            precondition(!flow.receipt(2) && flow.receipt(0))
            for _ in 0..<maximum {
                precondition(!flow.full(priority:priority,fast:fast))
                flow.frame()
            }
            precondition(flow.full(priority:priority,fast:fast))
            precondition(!flow.receipt(0) && !flow.receipt(UInt32(maximum+1)))
            precondition(flow.receipt(1) && !flow.receipt(1))
            precondition(!flow.full(priority:priority,fast:fast))
            flow.frame()
            precondition(flow.full(priority:priority,fast:fast))
            precondition(flow.receipt(UInt32(maximum+1)))
            for id in 1...5000 {
                flow.frame()
                precondition(flow.receipt(UInt32(maximum+1+id)) && !flow.full(priority:priority,fast:fast))
            }
            for _ in 0..<maximum {flow.frame()}
            precondition(flow.full(priority:priority,fast:fast))
            flow.expire()
            precondition(!flow.full(priority:priority,fast:fast) && !flow.receipt(0))
            flow.frame()
            precondition(flow.receipt(UInt32(maximum+5002)))
            precondition(flow.full(priority:priority,fast:fast))
        }
        print("PASS receive credits at standard and high rates, congestion cap, 20000 frames, missing ACK recovery")
    }
    static func main(){
        credits()
        let zero=Data(repeating:0,count:LANAudioChannel.blockSize)
        let net=DispatchQueue(label:"padside.test.ack")
        for test in 0...7 {
            let audio=LANAudioChannel()
            precondition(!audio.supported && !audio.open(90,valid:{true}))
            audio.attach(queue:net){[weak audio] packet in
                guard let audio else{return}
                if packet == LANAudioChannel.capability {audio.receive(ack(0,0,0));return}
                let id=LANTextWire.id(Data(packet.dropFirst(5)))
                switch packet.first {
                case 0x89:
                    precondition(packet.count==9)
                    if test==1{audio.receive(ack(id,0,4));return}
                    if test==2{audio.close();return}
                    audio.receive(ack(id,0,1))
                case 0x8a:
                    let seq=LANTextWire.id(Data(packet.dropFirst(9)))
                    precondition(packet.count==1933 && packet[4]==136)
                    if seq==1{precondition(packet.suffix(1920)==zero)}
                    audio.receive(ack(id+1,seq,2))
                    if test==3 {return}
                    if test==7 && seq==1 {Thread.sleep(forTimeInterval:0.24)}
                    if (test==4 || test==7) && seq>1{return}
                    if test==5 {audio.receive(ack(id,seq+1,2));return}
                    if test==6 {audio.close();return}
                    audio.receive(ack(id,seq,2));audio.receive(ack(id,seq,2))
                case 0x8b:audio.receive(ack(id,0,3))
                default:preconditionFailure()
                }
            }
            precondition(audio.supported)
            let opened=audio.open(19,valid:{true})
            precondition(opened == (test != 1 && test != 2))
            if opened {
                precondition(!audio.write(Data([1]),ticket:19,valid:{true}))
                precondition(!audio.write(zero,ticket:18,valid:{true}))
                precondition(!audio.write(Data(repeating:1,count:1920),ticket:19,valid:{true}))
                let start=ProcessInfo.processInfo.systemUptime
                let ok=audio.write(zero,ticket:19,valid:{true})
                precondition(ok==(test==0 || test==4 || test==7))
                precondition(!audio.confirmed(19))
                if test==0 {
                    precondition(audio.write(Data(repeating:1,count:1920),ticket:19,valid:{true}))
                    net.sync{}
                    precondition(audio.confirmed(19) && !audio.confirmed(20))
                }
                if test==7 {
                    // Queue a second silent block, live data, then silence.
                    // A late reply to either probe cannot stand in for live PCM.
                    precondition(audio.write(zero,ticket:19,valid:{true}))
                    precondition(audio.write(Data(repeating:1,count:1920),ticket:19,valid:{true}))
                    precondition(audio.write(zero,ticket:19,valid:{true}))
                    net.sync{}
                    precondition(!audio.confirmed(19))
                    audio.receive(ack(19,2,2))
                    audio.receive(ack(18,3,2))
                    precondition(!audio.confirmed(19))
                    audio.receive(ack(19,3,2))
                    precondition(audio.confirmed(19))
                    audio.receive(ack(19,4,2))
                    precondition(audio.confirmed(19))
                    print("PASS delayed first live PCM confirmation, silence and old session ignored")
                }
                if test==4 {
                    for _ in 0..<LANAudioChannel.window {precondition(audio.write(zero,ticket:19,valid:{true}))}
                    precondition(!audio.write(zero,ticket:19,valid:{true}))
                }
                precondition(ProcessInfo.processInfo.systemUptime-start<0.68)
            }
            audio.stop(19,wait:true)
            precondition(!audio.confirmed(19))
            precondition(!audio.write(zero,ticket:19,valid:{true}))
            if test==0 {
                for n:UInt32 in 20...70 {
                    precondition(audio.open(n,valid:{true}))
                    precondition(audio.write(zero,ticket:n,valid:{true}))
                    precondition(!audio.confirmed(n))
                    precondition(audio.stop(n,wait:true))
                }
            }
            audio.close()
            precondition(!audio.supported && !audio.open(71,valid:{true}))
        }
        print("PASS wireless audio negotiate, 51 handoffs, bounded backlog, timeout, reject future/stale ACK, stop and disconnect")
    }
}
