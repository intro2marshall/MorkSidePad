
// Only the paired tablet owns the lock notice. The loopback renderer sees
// a normal stream shutdown, with no tablet ACK or lock packet forwarded.
private extension ClientTests {
    enum LockCase:String,CaseIterable {
        case screenOff,pauseBeforeLock,lock,duplicate,lockThenEOF,early,malformed,reverse,truncated,lost,legacy
        case wakeEarly,wakeZero,wakeShort,wakeLong,wakeTruncated,wakeReverse,wakeSplit
        // The same synthetic receiver retains one pending ID between sockets.
        case wakeStart,wrongID,resume,replay,oldGate,resumeFast,usedID
        var refused:Bool {[.wrongID,.replay,.oldGate,.usedID].contains(self)}
    }
    static func lockHost(_ listener:Int32,_ scenario:LockCase) {
        let fd=accept(listener,nil,nil)
        precondition(fd>=0)
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer{file.closeFile()}
        var timeout=timeval(tv_sec:4,tv_usec:0)
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
        func require(_ data:Data) {
            var bytes=[UInt8](repeating:0,count:data.count)
            let n=recv(fd,&bytes,bytes.count,MSG_WAITALL)
            precondition(n==data.count && data.elementsEqual(bytes),"unexpected renderer input in \(scenario)")
        }
        func ping(_ step:UInt8) {
            require(Data([5,0,0,0,8,0,0,0,0,0,0,0,step]))
            if step==3 && scenario == .wakeReverse {file.write(Data([16,0,0,0,16])+Data(repeating:1,count:16))}
            else if step==3 {file.write(Data([15,0,0,0,0]))}
            else {file.write(Data([0x85,0,0,0,8,0,0,0,0,0,0,0,step]))}
        }
        var greeting=hello
        if scenario == .resumeFast {greeting[13]=144;greeting[14]=0x82}
        require(greeting)
        file.write(Data([0x81,0,0,0,7,2,11,64,7,8,0,1]))
        file.write(Data([0x82,0,0,0,10,1,0,0,0,0,0,0,0,0,0]))
        ping(1)
        if scenario == .legacy {
            ping(2)
            file.write(Data([0x82,0,0,0,10,0,0,0,0,0,0,0,0,1,0]))
        }
        if scenario == .reverse || scenario == .wakeReverse {ping(3)}
        var extra:UInt8=0
        let n=recv(fd,&extra,1,0)
        precondition(n==0 || n<0 && errno==ECONNRESET,"lock leaked to renderer or did not close in \(scenario)")
    }
    static func lockCases(_ client:LANClient,_ peer:LANPeer,_ listener:Int32,_ hostPort:UInt16) {
        let packet=Data([0x0f,0,0,0,0])
        precondition(LANWire.lockCapability==Data([0x85,0,0,0,8])+Data("PSLOCK01".utf8))
        precondition(LANWire.size(packet,video:false)==0 && LANWire.size(packet,video:true)==nil)
        precondition(LANWire.valid(15,Data()) && !LANWire.valid(15,Data([0])))
        for i in 1...4 {
            var bad=packet;bad[i]=1
            precondition(LANWire.size(bad,video:false)==nil)
            precondition(LANWire.size(packet.prefix(i),video:false)==nil)
        }
        let wake=Data([16,0,0,0,16])
        precondition(LANWire.wakeCapability==Data([0x85,0,0,0,8])+Data("PSWAKE01".utf8))
        precondition(LANWire.size(wake,video:false)==16 && LANWire.size(wake,video:true)==nil)
        precondition(!LANWire.valid(16,Data(repeating:0,count:16)))
        for n in 0...255 {
            var header=wake;header[4]=UInt8(n)
            precondition(LANWire.size(header,video:false)==(n==16 ? 16:nil))
            precondition(LANWire.valid(16,Data(repeating:1,count:n))==(n==16))
        }
        var invalid=peer
        invalid.beforeSign={preconditionFailure("invalid resume asked for a signature")}
        for (port,id) in [(hostPort,Data(repeating:0,count:16)),(hostPort,Data(repeating:1,count:15)),
                          (hostPort,Data(repeating:1,count:17)),(nil,Data(repeating:1,count:16))] as [(UInt16?,Data)] {
            var refused=false
            client.start(peer:invalid,hostPort:port,resumeID:id){event in
                guard case .ended(_,false)=event,Thread.isMainThread,!refused else{preconditionFailure("bad resume accepted")}
                refused=true
            }
            let deadline=Date().addingTimeInterval(1)
            while !refused && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
            precondition(refused)
            client.stop()
        }
        var pending:Data?,previous:Data?
        for scenario in LockCase.allCases {
            let finished=DispatchSemaphore(value:0)
            if !scenario.refused {DispatchQueue.global().async{lockHost(listener,scenario);finished.signal()}}
            var id:Data?
            switch scenario {
            case .wrongID:
                var wrong=pending!
                wrong[wrong.startIndex]=wrong.first==1 ? 2:1
                id=wrong
            case .replay:id=previous!
            case .resume,.resumeFast,.usedID,.oldGate:id=pending!
            default:break
            }
            var events=[String](),terminal=false
            client.start(peer:peer,hostPort:hostPort,highRefresh:scenario == .resumeFast,resumeID:id) { event in
                precondition(Thread.isMainThread && !terminal,"late or off-main callback in \(scenario)")
                switch event {
                case .verified:preconditionFailure("unexpected preflight")
                case .requestingVideo:events.append("video")
                case .streaming:events.append("streaming")
                case .tabletLocked:events.append("lock");terminal=true
                case .lockedForResume(let received):
                    precondition(received.count==16 && received.contains{$0 != 0})
                    if scenario == .wakeSplit {
                        precondition(received==Data((0...15).map{UInt8($0*17)}))
                        precondition(LANPolicy.resumeService(received)=="padside-resume-00112233445566778899aabbccddeeff")
                    }
                    if scenario == .resume {precondition(received != pending)}
                    previous=pending;pending=received
                    events.append("wake");terminal=true
                case .ended(_,let recoverable):
                    if [.lost,.legacy,.truncated,.wakeTruncated].contains(scenario) {
                        precondition(recoverable,"unexpected nonrecoverable loss in \(scenario)")
                    }
                    events.append("ended");terminal=true
                }
            }
            let deadline=Date().addingTimeInterval(5)
            while !terminal && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
            var expected=["video"]
            if !scenario.refused && scenario != .early && scenario != .wakeEarly {expected.append("streaming")}
            switch scenario {
            case .screenOff,.pauseBeforeLock,.lock,.duplicate,.lockThenEOF,.resumeFast:expected.append("lock")
            case .wakeSplit,.wakeStart,.resume:expected.append("wake")
            default:expected.append("ended")
            }
            let frames:UInt64=scenario.refused ? 0:(scenario == .legacy ? 2:1)
            precondition(events==expected && client.frames==frames,"\(scenario): \(events)")
            if !scenario.refused {precondition(finished.wait(timeout:.now()+1) == .success)}
            // Leave callbacks enabled while cancellation and EOF race the lock.
            RunLoop.main.run(until:Date().addingTimeInterval(0.08))
            if scenario.refused {
                var socket=pollfd(fd:listener,events:Int16(POLLIN),revents:0)
                precondition(poll(&socket,1,0)==0,"unexpected renderer connection in \(scenario)")
            }
            client.stop()
        }
        print("PASS production Android sender over paired TLS, screen off and pause preceding lock")
        print("PASS PSLOCK01 after render, fragmented and duplicate lock end once on main without .ended or renderer leakage")
        print("PASS early, malformed, reverse and truncated lock rejected, lost TLS recoverable, legacy tablet continues after unknown PONG")
        print("PASS PSWAKE01 before PSLOCK01, fragmented ID exact, early, zero, short, long, truncated and reverse wake rejected")
        print("PASS two production lock IDs over TLS, 60 and 144 Hz resume, no renderer for wrong, replayed, unsupported or consumed ID")
    }
}
