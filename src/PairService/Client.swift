import Foundation
import Darwin

enum PairClient {
    static func request(_ request:PairServiceRequest,active:()->Bool={true})throws->Data {
        guard active(),PairServiceRequest.parse(request.packet)==request else{throw PairServiceError.denied}
        #if WORKBENCH
        throw PairServiceError.denied
        #elseif DEVELOPMENT
        guard Bundle.main.bundleIdentifier=="local.morksidepad.development" else{throw PairServiceError.denied}
        return try PairVault().answer(request)
        #else
        let url=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/"+PairTrust.helperName)
        guard PairTrust.trustedExecutable(url) else{throw PairServiceError.denied}
        let proc=Process(),inputs=Pipe(),outputs=Pipe(),done=DispatchSemaphore(value:0)
        let writer=inputs.fileHandleForWriting,reader=outputs.fileHandleForReading
        guard fcntl(writer.fileDescriptor,F_SETNOSIGPIPE,1)==0 else{throw PairServiceError.denied}
        proc.executableURL=url
        proc.environment=[:]
        proc.standardInput=inputs
        proc.standardOutput=outputs
        proc.standardError=FileHandle.nullDevice
        proc.terminationHandler={_ in done.signal()}
        try proc.run()
        defer {
            try? writer.close()
            try? reader.close()
            if proc.isRunning {proc.terminate()}
        }
        guard PairTrust.linked(parent:getpid(),child:proc.processIdentifier),active() else{throw PairServiceError.denied}
        try writer.write(contentsOf:request.packet)
        try writer.close()
        // Do not leave a request behind when the tablet disconnects or the
        // user cancels a connection while a system prompt is on screen.
        let limit=DispatchTime.now()+request.timeout
        while done.wait(timeout:.now()+0.2) == .timedOut {
            guard DispatchTime.now()<limit,active() else{throw PairServiceError.denied}
        }
        guard active(),proc.terminationReason == .exit,
              proc.terminationStatus==0,let response=try reader.read(upToCount:73),
              request.accepts(response) else{throw PairServiceError.denied}
        return response
        #endif
    }
}
