import AppKit
import AVFAudio
import QuartzCore
import CoreAudio
import Darwin

// Disposable, unsaved test windows in a different process from the signal.
// Never change playback devices, set levels or use an input device.
private func say(_ value:String){print(value);fflush(stdout)}

private enum Signal {
    private static func read(_ object:AudioObjectID,_ key:AudioObjectPropertySelector,
                             _ scope:AudioObjectPropertyScope=kAudioObjectPropertyScopeGlobal)->UInt32? {
        var address=AudioObjectPropertyAddress(mSelector:key,mScope:scope,mElement:0)
        var word:UInt32=0, size:UInt32=4
        guard AudioObjectGetPropertyData(object,&address,0,nil,&size,&word)==noErr,size==4 else{return nil}
        return word
    }
    static func run() throws {
        let engine=AVAudioEngine(),node=AVAudioPlayerNode()
        let fmt=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
        let samples=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:48000)!
        samples.frameLength=48000
        var seed:UInt32=7854, previous:Float=0
        for i in 0..<Int(samples.frameLength){
            seed=seed &* 1664525 &+ 1013904223
            let raw=Float(seed>>16)/32768-1
            previous=0.6*previous+0.4*raw
            for j in 0...1{samples.floatChannelData![j][i]=previous*0.0025}
        }
        engine.attach(node)
        if #available(macOS 27.0,*) {
            try engine.connectNode(node,to:engine.mainMixerNode,format:fmt)
        } else {engine.connect(node,to:engine.mainMixerNode,format:fmt)}
        node.scheduleBuffer(samples,at:nil,options:.loops)
        try engine.start()
        if #available(macOS 27.0,*) {try node.playAudio()} else {node.play()}
        defer{node.stop();engine.stop()}
        DispatchQueue.global().asyncAfter(deadline:.now()+65){exit(2)}
        say("PLAY")
        let system=AudioObjectID(kAudioObjectSystemObject)
        while let cmd=readLine(),cmd=="status" {
            let d=read(system,kAudioHardwarePropertyDefaultOutputDevice) ?? 0
            // Process-level flags belong to this player. They do not indicate
            // the separate private tap's mute state or acoustic output.
            let audible=read(system,kAudioHardwarePropertyProcessIsAudible)
            let muted=read(d,kAudioDevicePropertyProcessMute) ?? read(d,kAudioDevicePropertyProcessMute,kAudioObjectPropertyScopeOutput)
            let local=(read(d,kAudioDevicePropertyTransportType)==kAudioDeviceTransportTypeBuiltIn)
            say("engine=\(engine.isRunning && node.isPlaying) builtin=\(local) audibleFlag=\(audible.map{String($0)} ?? "-") processMute=\(muted.map{String($0)} ?? "-")")
        }
    }
}

@main final class FocusProbe:NSObject,NSApplicationDelegate {
    private var previous:NSRunningApplication?
    private var animate=false
    private var windows=[String:NSWindow]()
    static func main() throws {
        guard CommandLine.arguments.count==2 else{exit(2)}
        if CommandLine.arguments[1]=="--signal"{try Signal.run();return}
        guard ["--windows","--motion"].contains(CommandLine.arguments[1]) else{exit(2)}
        let app=NSApplication.shared,owner=FocusProbe()
        owner.animate=CommandLine.arguments[1]=="--motion"
        owner.previous=NSWorkspace.shared.frontmostApplication
        app.setActivationPolicy(.accessory)
        app.delegate=owner
        withExtendedLifetime(owner){app.run()}
    }
    // A synthetic animation uses only our own view. A moving background
    // exercises the continuous video path without opening a media player.
    private func graph(_ view:NSView){
        view.wantsLayer=true
        guard let root=view.layer else{return}
        root.masksToBounds=true
        let w=view.bounds.width,h=view.bounds.height
        root.backgroundColor=NSColor(srgbRed:0.06,green:0.13,blue:0.23,alpha:1).cgColor
        for n in 0..<62 {
            let k=Double(n)
            let bar=CALayer()
            bar.anchorPoint=CGPoint(x:0.5,y:0)
            bar.position=CGPoint(x:w*(0.04+0.92*(k+0.5)/62),y:0.07*h)
            bar.bounds=CGRect(x:0,y:0,width:w*0.011,height:h*0.80)
            bar.cornerRadius=5
            bar.backgroundColor=NSColor(srgbRed:0.12,green:0.51+0.22*k/62,blue:0.98,alpha:0.95).cgColor
            let a=CAKeyframeAnimation(keyPath:"transform.scale.y")
            a.values=(0...120).map{n->Double in
                let v=Double(n)*Double.pi/60
                return 0.53+0.24*sin(2*v+k/7)+0.13*cos(4*v-k/4)+0.08*cos(3*v+k)
            }
            a.duration=3.2;a.repeatCount = .infinity
            root.addSublayer(bar);bar.add(a,forKey:"level")
        }
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard let layout=PadScreens.current() else{say("NO_SCREEN");exit(1)}
        for (key,display) in [("pad",layout.pad),("mac",layout.main)] {
            let area=display.usable
            let moving=animate && key=="pad"
            let width=moving ? floor(area.width*0.90):330
            let height=moving ? floor(area.height*0.82):108
            let r=CGRect(x:area.midX-width/2,y:CGDisplayBounds(layout.main.id).height-area.midY-height/2,width:width,height:height)
            let w=NSWindow(contentRect:r,styleMask:[.titled],backing:.buffered,defer:false)
            w.isReleasedWhenClosed=false
            w.title="padside  ·  声音测试"
            let text=NSTextField(labelWithString:key=="mac" ? "Mac 主屏":"小米 Pad")
            text.font = .systemFont(ofSize:20,weight:.semibold)
            text.alignment = .center
            text.frame=CGRect(x:12,y:56,width:306,height:32)
            let label=NSTextField(labelWithString:"正在检查声音是否跟随焦点，稍后自动关闭")
            label.frame=CGRect(x:8,y:20,width:314,height:25)
            label.alignment = .center;label.textColor = .secondaryLabelColor
            if moving,let view=w.contentView {
                graph(view);text.textColor = .white;label.textColor = .white
                text.frame.origin=CGPoint(x:width/2-153,y:height-50)
                label.frame.origin=CGPoint(x:width/2-157,y:height-80)
            }
            w.contentView?.addSubview(text);w.contentView?.addSubview(label)
            w.setFrameOrigin(r.origin);w.orderFrontRegardless();windows[key]=w
        }
        NSApp.activate(ignoringOtherApps:true)
        windows["mac"]?.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4){[self] in say(focus())}
        DispatchQueue.main.asyncAfter(deadline:.now()+65){[self] in finish()}
        DispatchQueue.global().async{[self] in
            while let cmd=readLine(){
                DispatchQueue.main.async{[self] in
                    guard focus() != "LOST" else{say("LOST");return}
                    if let w=windows[cmd] {w.makeKeyAndOrderFront(nil)}
                    say(focus())
                }
            }
            DispatchQueue.main.async{[self] in finish()}
        }
    }
    private func focus()->String{
        guard NSApp.isActive,NSWorkspace.shared.frontmostApplication?.processIdentifier==getpid(),
              let layout=PadScreens.current(),let active=NSApp.keyWindow,
              let screen=active.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else{return "LOST"}
        for (key,id) in [("mac",layout.main.id),("pad",layout.pad.id)] where active===windows[key] && screen.uint32Value==id{return key}
        return "LOST"
    }
    private func finish(){
        let restore=focus() != "LOST"
        for w in windows.values{w.orderOut(nil)}
        if restore{previous?.activate(options:[])}
        NSApp.terminate(nil)
    }
}
