import Foundation
import Darwin

/// Text never travels through the unauthenticated video listener. Use the
/// verified receiver's one-session, loopback-only control channel, as for sound.
final class PadUSBText {
    private var link:Link?
    private var nextAttempt:TimeInterval=0
    private let worker=DispatchQueue(label:"local.padside.usb.ime",qos:.userInitiated)
    func sync(viewer:UInt16?) {
        precondition(Thread.isMainThread)
        let desired=(UserDefaults.standard.object(forKey:PadTextField.preference) as? Bool ?? true) ? viewer:nil
        if desired != link?.viewer {
            link?.cancel();link=nil;nextAttempt=0
        }
        guard link==nil,let port=desired,port>1024,ProcessInfo.processInfo.systemUptime>=nextAttempt else{return}
        let session=Link(port)
        link=session
        worker.async{[weak self] in
            session.run()
            DispatchQueue.main.async{[weak self] in
                guard let self,self.link===session else{return}
                self.link=nil
                self.nextAttempt=ProcessInfo.processInfo.systemUptime+2
            }
        }
    }
    private final class Link {
        let viewer:UInt16
        let lock=NSLock()
        let queue=DispatchQueue(label:"local.padside.usb.text",qos:.userInitiated)
        let target=PadTextInput(systemRelease:true)
        var stopped=false
        weak var wire:USBListener?
        init(_ viewer:UInt16){self.viewer=viewer}
        func valid()->Bool{lock.lock();defer{lock.unlock()};return !stopped}
        func cancel(){
            lock.lock();stopped=true;let stream=wire;lock.unlock()
            target.dismiss()
            if let stream,stream.peer>=0{Darwin.shutdown(stream.peer,SHUT_RDWR)}
        }
        func run(){
            let receiver=Receiver.touch
            guard valid(),isTablet(),receiver.verified,let version=receiver.versionCode,version>=21,
                  Receiver.touchIsFront(),valid(),let listener=USBListener() else{return}
            let id=UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:"")
            let name="localabstract:padside_editor_"+id
            guard usb(["reverse","--no-rebind",name,"tcp:\(listener.port)"],timeout:3).ok else{return}
            defer {
                cancel()
                if isTablet(){removeReverse(name,listener.port)}
            }
            guard valid(),usb(["shell","am","broadcast","--receiver-registered-only",
                  "-a","local.padside.touch.OPEN_EDITOR","-p",receiver.rawValue,
                  "--ei","port",String(viewer),"--es","session",id],timeout:3).ok,
                  listener.acceptGreeting(Array(("PI01"+id).utf8),timeout:2.5,keepGoing:valid),valid() else{return}
            lock.lock();wire=listener;lock.unlock()
            let editor=PadTextSession(target:target,queue:queue){[weak self,weak listener] bytes in
                guard let self,let listener,valid() else{return}
                if !self.send(bytes,listener.peer){self.cancel()}
            }
            defer{queue.sync{editor.stop()}}
            guard valid(),send(LANTextWire.capability,listener.peer) else{return}
            // Version 23 keeps keyboard taps out of the Bluetooth digitizer
            // and the video-host pointer path. Send changes immediately and
            // renew only while the keyboard is visible. All writes serialize.
            let refresh:DispatchSourceTimer? = version>=23 ? DispatchSource.makeTimerSource(queue:queue):nil
            if let refresh {
                let notify:()->Void={ [weak self,weak editor] in
                    guard let self,valid() else{return}
                    editor?.updateUSBRegion(target.usbRows)
                }
                target.monitorUSBRegion{[weak self] in self?.queue.async{notify()}}
                refresh.schedule(deadline:.now()+0.85,repeating:0.85)
                refresh.setEventHandler(handler:notify)
                refresh.resume()
            }
            defer{
                target.monitorUSBRegion(nil)
                refresh?.cancel()
            }
            while valid(){
                var slot=pollfd(fd:listener.peer,events:Int16(POLLIN),revents:0)
                let n=poll(&slot,1,500)
                if n==0 || (n<0 && errno==EINTR) {continue}
                guard n>0,let header=read(5,listener.peer),let kind=header.first else{return}
                let length:Int
                if kind==11 && version>=23 && header==Data([11,0,0,0,12]) {length=12}
                else if ((7...9).contains(kind) || (kind==13 && version>=24)),let size=LANWire.size(header,video:false) {length=size}
                else{return}
                guard let data=read(length,listener.peer),valid() else{return}
                queue.sync{if valid(){editor.handle(kind,data)}}
            }
        }
        private func send(_ data:Data,_ fd:Int32)->Bool {
            data.withUnsafeBytes{Darwin.send(fd,$0.baseAddress!,data.count,0)==data.count}
        }
        private func read(_ count:Int,_ fd:Int32)->Data? {
            var data=Data(count:count)
            let n=data.withUnsafeMutableBytes{Darwin.recv(fd,$0.baseAddress!,count,MSG_WAITALL)}
            return n==count ? data:nil
        }
    }
}
