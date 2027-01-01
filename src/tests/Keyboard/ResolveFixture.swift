import AppKit
import Darwin

// Only ever use the dedicated fixture executable owned by this test process.
@main struct ResolveFixture {
    static func main(){
        let args=CommandLine.arguments
        guard args.count==5,let pid=Int32(args[1]),let x=Double(args[2]),let y=Double(args[3]),
            let active=NSWorkspace.shared.frontmostApplication,active.processIdentifier==pid,
            let path=active.executableURL?.resolvingSymlinksInPath().path,
            path==URL(fileURLWithPath:args[4]).resolvingSymlinksInPath().path else{print("INACTIVE");exit(2)}
        for _ in 0..<3 {
        let target=PadTextField.resolve(x:UInt16(x*65535/2880),y:UInt16(y*65535/1800))
        print("eligible=\(target?.pid==pid && target?.stillFocused()==true)")
        if target != nil {break}
        Thread.sleep(forTimeInterval:0.105)
        }
    }
}
