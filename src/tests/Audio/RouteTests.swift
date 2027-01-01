import Foundation
import Darwin

@main enum RouteTests {
    static func main(){
        let m=CGRect(x:0,y:0,width:1500,height:950)
        let main=Display(id:1,bounds:m,usable:m)
        let left=CGRect(x:-1000,y:0,width:1000,height:700)
        let right=CGRect(x:1500,y:0,width:1000,height:700)
        let top=CGRect(x:0,y:-700,width:1000,height:700)
        let bottom=CGRect(x:0,y:950,width:1000,height:700)
        for r in [left,right,top,bottom] {
            let pad=Display(id:2,bounds:r,usable:r)
            let layout=Layout(main:main,pad:pad,others:[])
            precondition(!AudioFocus.onPad(layout,window:nil))
            precondition(AudioFocus.onPad(layout,window:nil,desktop:pad.id))
            precondition(!AudioFocus.onPad(layout,window:nil,desktop:main.id))
            precondition(!AudioFocus.onPad(layout,window:m,desktop:pad.id))
            precondition(AudioFocus.onPad(layout,window:r,desktop:main.id))
            precondition(!AudioFocus.onPad(layout,window:.zero))
            precondition(!AudioFocus.onPad(layout,window:.infinite))
            precondition(!AudioFocus.onPad(layout,window:CGRect(x:5000,y:4000,width:200,height:180)))
            for i in 0...100 {
                let w=CGFloat(i)-50
                let b:CGRect
                switch r {
                case left:b=CGRect(x:-50-w,y:210,width:100,height:100)
                case right:b=CGRect(x:m.maxX-50+w,y:210,width:100,height:100)
                case top:b=CGRect(x:200,y:-50-w,width:100,height:100)
                default:b=CGRect(x:200,y:m.maxY-50+w,width:100,height:100)
                }
                precondition(AudioFocus.onPad(layout,window:b) == (i>50))
            }
        }
        print("PASS 4 arrangements, 404 focus boundaries, desktop clicks, no cursor takeover, unowned windows")
        var recovery=AudioRecovery()
        for _ in 0..<100 {
            precondition(recovery.delay(after:.silence)==0.06 && recovery.failures==0)
        }
        precondition(recovery.delay(after:.audioChange)==0.035)
        precondition(recovery.delay(after:.audioChange)==0.090)
        for _ in 0..<40 {_ = recovery.delay(after:.audioChange)}
        precondition(recovery.delay(after:.audioChange)==3)
        precondition(recovery.delay(after:.silence)==0.06)
        precondition(recovery.delay(after:.audioChange)==0.035)
        recovery.reset()
        for d in [0.6,1.6,4,10,10] {precondition(recovery.delay(after:.receiver)==d)}
        recovery.reset()
        precondition(recovery.failures==0)
        print("PASS local recovery after 100 silent intervals, short local retries and bounded receiver backoff")
        for mode in 0...6 { peer(mode) }
        print("PASS audio greeting, fragmented PCM, cold first ACK, negative readiness, missing and invalid acknowledgments")
    }
    static func peer(_ mode:Int) {
        let wire=AudioWire()!,port=wire.port
        let done=DispatchSemaphore(value:0)
        let session=String(repeating:"a",count:32)
        DispatchQueue.global().async{
            defer{done.signal()}
            let client=socket(AF_INET,SOCK_STREAM,0)
            guard client>=0 else{fatalError("socket")}
            defer{close(client)}
            var a=sockaddr_in()
            a.sin_len=UInt8(MemoryLayout<sockaddr_in>.size);a.sin_family=sa_family_t(AF_INET)
            a.sin_addr.s_addr=inet_addr("127.0.0.1");a.sin_port=port.bigEndian
            let result=withUnsafeMutablePointer(to:&a){p in p.withMemoryRebound(to:sockaddr.self,capacity:1){
                Darwin.connect(client,$0,socklen_t(MemoryLayout<sockaddr_in>.size))}}
            precondition(result==0)
            let hello=Array(((mode==1 ? "PS23":"PA01")+session).utf8)
            precondition(send(client,hello,hello.count,0)==hello.count)
            if mode==1 {return}
            var b:UInt8=0
            precondition(recv(client,&b,1,0)==1 && b==0x41)
            b=mode==2 ? 0x57:0x52
            precondition(send(client,&b,1,0)==1)
            if mode==2{return}
            var data=[UInt8](repeating:0,count:113)
            var left=AudioWire.bytes
            while left>0 {
                let n=recv(client,&data,min(113,left),0)
                precondition(n>0 && data.prefix(n).allSatisfy{$0==7});left-=n
            }
            if mode==3{return}
            if mode==4 {usleep(360000);return}
            if mode==6 {usleep(95000)}
            b=mode==5 ? 0x00:0x4b
            precondition(send(client,&b,1,0)==1)
        }
        let begin=Date()
        let connected=wire.connect(session,whileValid:{Date().timeIntervalSince(begin)<1})
        precondition(connected == (mode != 1 && mode != 2))
        if connected {
            precondition(!wire.write(Data(count:1919)))
            precondition(wire.write(Data(repeating:7,count:1920)) == (mode==0 || mode==6))
        }
        wire.finish()
        precondition(!wire.write(Data(repeating:0,count:1920)))
        precondition(done.wait(timeout:.now()+1) == .success)
    }
}
