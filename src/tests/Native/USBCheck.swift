import Foundation

@main enum USBTest {
    static func main() throws{
        let socket=TouchPipe()!,id=UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:"")
        let name="localabstract:padside_trial_"+id
        let path="/data/local/tmp/padside-check-"+id+".jar"
        func run(_ args:String...)->String{
            let t=Process(),p=Pipe()
            t.executableURL=URL(fileURLWithPath:"tools/platform-tools/adb")
            t.arguments=["-d"]+args;t.standardOutput=p;t.standardError=FileHandle.nullDevice
            do{try t.run()}catch{return "failed"}
            t.waitUntilExit()
            if t.terminationStatus != 0{return "failed"}
            return String(decoding:p.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        guard run("shell","getprop","ro.product.device")=="liuqin",run("shell","getprop","ro.product.model")=="23046RP50C",
              run("shell","test","!","-e",path)=="",run("push","build/native-check/usbcheck.jar",path) != "failed" else{
            print("SKIP no target or transfer not available");return
        }
        defer{_=run("shell","rm","--",path)}
        guard run("shell","chmod","400",path)=="",run("reverse","--no-rebind",name,"tcp:\(socket.port)") != "failed" else{
            print("FAIL reverse");return
        }
        defer{_=run("reverse","--remove",name)}
        let app=Process()
        app.executableURL=URL(fileURLWithPath:"tools/platform-tools/adb")
        app.arguments=["-d","shell","-T","CLASSPATH="+path,"app_process","/system/bin","local.padside.touch.UsbCheck",id]
        try app.run()
        var ok=socket.accept(id,version:23,keepGoing:{app.isRunning})
        if ok {
            let peer=(0..<32).map{UInt8($0)}
            for (i,cmd) in [ContactStage.waiting,.hold,.live,.live].enumerated(){
                guard let reply=socket.exchange(cmd,layout:[10,226,6,206,62,i==3 ? 13:4],restore:peer),reply.stage==cmd,reply.state==3 else{ok=false;break}
            }
            _=socket.send(.stop)
        }
        app.waitUntilExit()
        print(ok && app.terminationStatus==0 ? "PASS Mac TouchPipe to physical Pad 6 Pro and back":"FAIL hardware control channel")
    }
}
