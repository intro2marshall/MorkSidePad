import Foundation
import Darwin

private func isPipe(_ fd:Int32)->Bool {
    var info=stat()
    return fstat(fd,&info)==0 && (info.st_mode & S_IFMT)==S_IFIFO
}

// Pipes belong to the launching process. Reject files, terminals, sockets,
// trailing input, untrusted launchers and adopted children before any lookup.
private func serve() throws {
    let parent=getppid(),me=getpid()
    guard CommandLine.arguments.count==1,isPipe(STDIN_FILENO),isPipe(STDOUT_FILENO),
          PairTrust.linked(parent:parent,child:me) else{throw PairServiceError.denied}
    var input=Data()
    while let bytes=try FileHandle.standardInput.read(upToCount:PairServiceRequest.maximum+1-input.count),!bytes.isEmpty {
        input.append(bytes)
        guard input.count<=PairServiceRequest.maximum else{throw PairServiceError.denied}
    }
    guard let request=PairServiceRequest.parse(input),parent==getppid() else{throw PairServiceError.denied}
    alarm(UInt32(request.timeout)+1)
    let answer=try PairVault().answer(request)
    guard getppid()==parent,request.accepts(answer) else{throw PairServiceError.denied}
    try FileHandle.standardOutput.write(contentsOf:answer)
}

alarm(8)
signal(SIGPIPE,SIG_IGN)
let parentExit=DispatchSource.makeProcessSource(identifier:getppid(),eventMask:.exit,queue:.global())
parentExit.setEventHandler{_exit(1)}
parentExit.resume()
do {try serve()} catch {exit(1)}

