// Appended only to a throwaway copy so no fixture entry point exists in the shipped app.
extension LANEnrollment {
    func loopback(_ number:UInt16){
        let options=LANPolicy.authenticatedTLS(.main){ [weak self] trust,leaf in
            self?.inspect(trust,leaf) ?? false
        }
        options.requiredInterfaceType = .loopback
        let connection=NWConnection(host:.ipv4(.loopback),port:NWEndpoint.Port(rawValue:number)!,using:options)
        socket=connection
        destination="192.168.42.15"
        port=number
        connection.stateUpdateHandler={ [weak self] status in
            guard let self,!closed else{return}
            switch status {
            case .ready:beginProof()
            case .failed,.cancelled,.waiting:fail("fixture disconnected")
            default:break
            }
        }
        connection.start(queue:.main)
    }
}

@main enum PairingTests {
    static func validation(){
        for valid in ["10.0.0.2:1025","172.31.5.200:47846","192.168.100.210:65535"]{
            precondition(LANEnrollment.address(valid) != nil)
        }
        for bad in ["127.0.0.1:9999","10.0.0.01:2000","10.0.0.1:02000","10.0.0.1:0","10.0.0.1:1024",
                    "172.32.2.2:47846","8.8.8.8:47846","[::1]:2048","test.local:1234","192.168.1.1:65536",
                    "10.0.0.1:2048/","10.0.0.1:2048\n","10.0.0.1:2048:10","192.168.1:1234"]{
            precondition(LANEnrollment.address(bad)==nil)
        }
        precondition(LANEnrollment.accepted("morkpair-123456"))
        var request=WirelessPairDisplay(step:.compare,code:"current")
        precondition(request.matchesConfirmation("current"))
        precondition(!request.matchesConfirmation("stale") && !request.matchesConfirmation(""))
        request.step = .waiting
        precondition(!request.matchesConfirmation("current"))
        request.step = .failed
        precondition(!request.matchesConfirmation("current"))
        for value in ["morkpair-000000","morkpair-12345","morkpair-１２３４５６","morkpair-123456 ","other-123456"]{
            precondition(!LANEnrollment.accepted(value))
        }
        precondition(LANPeer.displayName("Tablet 12+") != nil && LANPeer.displayName("bad\nname")==nil)
        let point=try! PairIdentity.publicPoint()
        let zero=Data(repeating:0,count:32)
        precondition(LANEnrollment.transcript(Data("PSW1".utf8)+zero,zero,point)==nil)
        precondition(LANEnrollment.transcript(Data("MSP1".utf8)+zero,zero,Data(repeating:0,count:65))==nil)
        var hello=Data([1,0,0,0,10,0,2,0x0a,0,0x06,0x40,1,0x18,90,0x83])
        for fps in 0...255 {
            hello[13]=UInt8(fps)
            precondition(LANWire.hello(hello,highRefresh:true)==(30...144).contains(fps))
            precondition(LANWire.hello(hello)==(30...60).contains(fps))
        }
        hello[13]=60
        for codecs in 0...255 {
            hello[14]=UInt8(codecs)
            precondition(LANWire.hello(hello)==(0x81...0x83).contains(codecs))
        }
        hello[14]=0x82
        for (w,h,dpi,accepted) in [(320,320,70,true),(4096,2560,1000,true),(4096,2562,1000,false),
                                    (320,320,69,false),(1600,2560,1001,false),(1279,800,200,false),
                                    (318,900,200,false),(2400,1600,230,true),(1600,2400,230,true)]{
            for (i,number) in [w,h,dpi].enumerated(){
                hello[7+i*2]=UInt8(number>>8)
                hello[8+i*2]=UInt8(number&255)
            }
            precondition(LANWire.hello(hello)==accepted)
        }
        precondition(LANWire.size(Data([11,0,0,0,10]),video:false)==10)
        precondition(LANWire.size(Data([11,0,0,0,10]),video:true)==nil)
        let telemetry=Data([7,208,1,30,0,3,4,0,0,144])
        precondition(LANWire.valid(11,telemetry))
        for index in [0,2,4,6,8]{
            var bad=telemetry
            bad[index]=255
            precondition(!LANWire.valid(11,bad))
        }
        precondition(LANWire.valid(0x81,Data([1,0x0a,0,0x06,0x40,1,1])))
        precondition(!LANWire.valid(0x81,Data([3,0x0a,0,0x06,0x40,1,1])))
        print("PASS private endpoint validation, invitations, v2 30–144 Hz, AVC/HEVC, geometry and telemetry")
    }

    static func main()throws{
        validation()
        try ReturnChecks.run()
        WindowChecks.model()
        WindowChecks.loopback(hz:144,legacy:true)
        for hz in [60,90,120,144] {WindowChecks.loopback(hz:hz)}
        WindowChecks.loopback(hz:144,stall:true)
        let scenarios=["accepted","macCancel","macCancelWaiting","tabletReject","badSignature","otherProtocol","wrongPin","wrongReceipt","accepted"]
        let process=Process(),output=Pipe()
        process.executableURL=URL(fileURLWithPath:CommandLine.arguments[1])
        process.arguments=Array(CommandLine.arguments.dropFirst(2))+scenarios
        process.standardOutput=output
        try process.run()
        defer{if process.isRunning{process.terminate()}}
        let signal=output.fileHandleForReading
        let info=signal.readData(ofLength:2)
        precondition(info.count==2)
        let port=UInt16(info[0])<<8 | UInt16(info[1])
        for scenario in scenarios{
            var done=false,matched=false
            PairIdentity.signs=0
            PairIdentity.bad=scenario=="badSignature"
            LANPeer.saved=scenario=="wrongPin" ? LANPeer(address:"192.168.42.15",port:port,
                fingerprint:Data(repeating:1,count:32)):nil
            var job:LANEnrollment!
            job=LANEnrollment(active:{true},change:{view in
                guard view.step == .compare else{return}
                precondition(PairIdentity.signs==0)
                precondition(view.code.utf8.count==19)
                precondition(signal.readData(ofLength:19)==Data(view.code.utf8))
                matched=true
                if scenario=="macCancel"{job.cancel();done=true}
                else{job.confirm();job.confirm()}
            },finish:{peer,reason in
                precondition((peer != nil)==(scenario=="accepted"),"unexpected outcome \(scenario)")
                if let peer{
                    let hint=Data(SHA256.hash(data:try! PairIdentity.publicPoint()))
                    precondition(peer.port==port && peer.clientHint==hint && peer.address=="192.168.42.15")
                    precondition(peer.deviceName=="Test Tablet")
                }
                done=true
            })
            job.loopback(port)
            let until=Date(timeIntervalSinceNow:8)
            while !done,Date()<until{
                RunLoop.current.run(until:Date(timeIntervalSinceNow:0.02))
                if matched,scenario=="macCancelWaiting" {
                    var fd=pollfd(fd:signal.fileDescriptor,events:Int16(POLLIN),revents:0)
                    if Darwin.poll(&fd,1,0)==1 {
                        precondition(signal.readData(ofLength:1)==Data([9]))
                        job.cancel()
                        done=true
                    }
                }
            }
            precondition(done,"timed out: \(scenario)")
            precondition(matched != ["otherProtocol","wrongPin"].contains(scenario),"comparison: \(scenario)")
            precondition(PairIdentity.signs==(matched && scenario != "macCancel" ? 1:0))
            job.cancel()
            job=nil
            print("PASS TLS 1.3 \(scenario)")
        }
        process.waitUntilExit()
        precondition(process.terminationStatus==0)
        print("PASS public-key migration, 16 hosts, manual selection, renaming, revocation and rollback")
    }
}
