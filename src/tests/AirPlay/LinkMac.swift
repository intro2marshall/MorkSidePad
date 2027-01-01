
// Compiled into the same file as AirTouchLink by LinkMacCheck.sh only.
private enum PairIdentity {
    static let testKey:SecKey=SecKeyCreateRandomKey([
        kSecAttrKeyType as String:kSecAttrKeyTypeECSECPrimeRandom,
        kSecAttrKeySizeInBits as String:256,
        kSecAttrIsPermanent as String:false
    ] as CFDictionary,nil)!
    static var beforeSign:(()->Void)?
    static func signChallenge(_ data:Data,active:()->Bool)throws->Data{
        beforeSign?()
        guard let result=SecKeyCreateSignature(testKey,.ecdsaSignatureMessageX962SHA256,
                                               data as CFData,nil) as Data? else{throw PairError.localKey}
        return result
    }
}

@main private enum LinkMacTests {
    static func policy(){
        for port:UInt16 in [0,1,443,1024,1025,47847,65535] {
            let hint=Data("PSA1".utf8)+withUnsafeBytes(of:port.bigEndian){Data($0)}
            precondition(AirTouchRoute.invitation(hint)?.rawValue==(port>1024 ? port:nil))
            precondition(AirTouchRoute.invitation(hint.dropLast())==nil)
            precondition(AirTouchRoute.invitation(hint+Data([0]))==nil)
            precondition(AirTouchRoute.invitation(Data("PSW1".utf8)+hint.suffix(2))==nil)
        }
        let here=IPv4Address("192.168.19.20")!.rawValue
        for ip in ["192.168.19.33","192.168.19.0","192.168.19.255","192.168.19.20","192.168.18.21","127.0.0.1","8.8.8.8"]{
            precondition(AirTouchRoute.sameLAN(here,IPv4Address(ip)!.rawValue,Data([255,255,255,0]))==(ip=="192.168.19.33"))
        }
        let mask=Data(repeating:255,count:8)+Data(repeating:0,count:8)
        for prefix in ["fe80","fd00","2001","ff02","::"] {
            let p=prefix=="::" ? ":" : prefix+":"
            let a=IPv6Address(p+":1")!.rawValue,b=IPv6Address(p+":2")!.rawValue
            precondition(AirTouchRoute.sameLAN(a,b,mask)==["fe80","fd00","2001"].contains(prefix))
            precondition(!AirTouchRoute.sameLAN(a,a,mask))
            precondition(!AirTouchRoute.sameLAN(a,IPv6Address("fd00:1234::2")!.rawValue,mask))
        }
        print("PASS unicast LAN, scoped IPv6 prefix, malformed invitation and port boundaries")
    }
    static let process=Process()
    static let input=Pipe(),output=Pipe()
    static var fingerprint=Data()
    static var listener:NWListener!
    static var session:AirTouchRequest?
    static var invitation:NWConnection?
    static var index=0
    static func main(){
        policy()
        process.executableURL=URL(fileURLWithPath:CommandLine.arguments[1])
        process.arguments=Array(CommandLine.arguments.dropFirst(2))
        process.standardInput=input;process.standardOutput=output
        try! process.run()
        let pub=SecKeyCopyPublicKey(PairIdentity.testKey)!
        input.fileHandleForWriting.write(SecKeyCopyExternalRepresentation(pub,nil)! as Data)
        fingerprint=output.fileHandleForReading.readData(ofLength:32)
        precondition(fingerprint.count==32)
        let options=NWParameters.udp
        options.requiredInterfaceType = .loopback
        listener=try! NWListener(using:options,on:.any)
        listener.newConnectionHandler={udp in
            invitation=udp
            udp.start(queue:.main)
            udp.receiveMessage{bytes,_,complete,error in
                defer{udp.cancel();invitation=nil}
                precondition(complete && error==nil)
                let path=udp.currentPath!
                precondition(path.status == .satisfied && path.usesInterfaceType(.loopback))
                guard case .hostPort(let local,let port)=path.localEndpoint,
                      case .hostPort(let remote,_)=udp.endpoint,
                      let tlsPort=AirTouchRoute.invitation(bytes!) else{fatalError("missing path")}
                precondition(port==listener.port && path.availableInterfaces.contains(where:{$0.type == .loopback}))
                precondition(AirTouchRoute.from(udp)==nil) // production rejects loopback
                connect(local,remote,tlsPort)
            }
        }
        listener.stateUpdateHandler={state in if case .ready=state{next()}}
        listener.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+20){fatalError("fixture timeout")}
        dispatchMain()
    }
    static func next(){
        if index==7 {
            listener.cancel()
            process.waitUntilExit()
            precondition(process.terminationStatus==0)
            print("PASS IPv4 and IPv6 UDP currentPath endpoints, TLS 1.3 pin refusal, wrong challenge, cancellation, FAIL, EOF and two full tablet LINK exchanges")
            exit(0)
        }
        let value=listener.port!.rawValue
        input.fileHandleForWriting.write(withUnsafeBytes(of:value.bigEndian){Data($0)})
    }
    static func connect(_ local:NWEndpoint.Host,_ remote:NWEndpoint.Host,_ port:NWEndpoint.Port){
        let i=index
        var pin=fingerprint
        if i==0 {pin[0] ^= 1}
        let peer=LANPeer(address:"192.168.9.10",port:47846,fingerprint:pin)
        let options=LANPolicy.tls(pin,.main)
        options.requiredLocalEndpoint = .hostPort(host:local,port:.any)
        options.requiredInterfaceType = .loopback
        let socket=NWConnection(host:remote,port:port,using:options)
        var called=false
        PairIdentity.beforeSign={
            precondition(i>=2)
            if i==2{DispatchQueue.main.sync{session!.close()}}
        }
        session=AirTouchRequest(socket:socket,peer:peer,onRequest:{ request in
            precondition(!called && !request.cancelled && i>=3)
            called=true
            if i==3{return request.finish(false)}
            request.arm(Data(repeating:7,count:32))
            if i != 4{request.finish(true)}
        },onClose:{message in
            precondition(message==nil && called==(i>=3) && index==i && session!.cancelled)
            session!.finish(true)
            session=nil
            index+=1
            DispatchQueue.main.async{next()}
        })
        session!.start()
    }
}
