import Foundation
import CoreAudio
import Darwin
import os

enum AudioIssue:Error,Equatable {
    case receiver, output, authorization, unavailable, silence
    var message:String {
        switch self {
        case .receiver:return "请确认平板正在显示 MorkSidePad，且两端都已更新。"
        case .output:return "请确认连接正常，平板未静音且正在使用内置扬声器。"
        case .authorization:return "无法读取应用声音。请检查 Mac 的系统录音权限。"
        case .unavailable:return "应用停止输出或音频格式发生变化。"
        case .silence:return "没有收到有效声音。请检查播放状态和系统录音权限。"
        }
    }
}

// User intent and screen ownership are rechecked on the main thread. A
// bounded lease also covers a stalled UI or a permission prompt mid-start.
final class AudioSession {
    let speaker:String
    let viewer:UInt16
    let wireless:LANAudioChannel?
    private let ticket=UInt32.random(in:1...UInt32.max)
    private let lock=NSLock()
    private var expiry:TimeInterval=0
    private var cancelled=false
    private var cancelledAt:TimeInterval=0
    private var requestedAt:TimeInterval=0
    private var becameAudible=false
    private static let timing=Logger(subsystem:"local.padside.audio",category:"timing")
    private weak var activeWire:AudioWire?
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}

    init(speaker:String,viewer:UInt16,wireless:LANAudioChannel?=nil) {
        self.speaker=speaker;self.viewer=viewer;self.wireless=wireless
        requestedAt=now;renew()
    }
    func renew(){lock.lock();expiry=now+1;lock.unlock()}
    func cancel(){
        lock.lock()
        guard !cancelled else{lock.unlock();return}
        cancelled=true;cancelledAt=now
        // Signal EOF first. Keep the endpoint pinned until the worker sees
        // the receiver discard queued samples or the short deadline expires.
        if let wire=activeWire {Darwin.shutdown(wire.peer,SHUT_WR)}
        lock.unlock()
        wireless?.stop(ticket,wait:false)
    }
    func valid()->Bool{lock.lock();defer{lock.unlock()};return !cancelled && now<expiry}

    // Only a verified, currently visible receiver can open this one-use
    // loopback tunnel. Do not log session identifiers or audio data.
    func withReceiver(prepare:()throws->Void = {}, _ stream:(AudioWire)throws->Void) throws {
        let receiver=Receiver.touch
        guard valid(),viewer>1024,isTablet(),receiver.verified,Receiver.touchIsFront(),
              let version=receiver.versionCode,version>=14,valid(),let wire=AudioWire() else{throw AudioIssue.receiver}
        try prepare()
        guard valid() else{throw AudioIssue.unavailable}
        let session=UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:"")
        let name="localabstract:padside_audio_"+session
        guard usb(["reverse","--no-rebind",name,"tcp:\(wire.port)"],timeout:3).ok else{throw AudioIssue.receiver}
        defer {
            wire.finish()
            if isTablet(){removeReverse(name,wire.port)}
        }
        guard valid(),usb(["shell","am","broadcast","--receiver-registered-only","-a","local.padside.touch.PLAY_AUDIO",
                           "-p",receiver.rawValue,"--ei","port",String(viewer),"--es","session",session],timeout:3).ok,
              wire.connect(session,whileValid:valid) else{throw AudioIssue.output}
        lock.lock();activeWire=wire;lock.unlock()
        defer {lock.lock();activeWire=nil;lock.unlock()}
        guard valid() else{throw AudioIssue.unavailable}
        try stream(wire)
    }

    func run(onWaiting:()->Void,onReady:()->Void) throws {
        guard !speaker.isEmpty else{throw AudioIssue.unavailable}
        let source=ProcessTap()
        let wifi=wireless != nil
        var phase="preflight"
        var prepared=0,opened=0,accepted=0
        func elapsed()->Int {Int((now-requestedAt)*1000)}
        defer{
            source.stop()
            if !becameAudible && valid() && phase != "quiet" {
                Self.timing.debug("startup failed wifi=\(wifi,privacy:.public) stage=\(phase,privacy:.public) ms=\(elapsed(),privacy:.public)")
            }
        }
        func finish(_ flush:()->Bool) {
            let begin=now
            let ack=flush()
            let released=now
            if !source.restoreSpeaker(){source.stop()}
            let end=now
            lock.lock();let cancelledAt=self.cancelledAt;lock.unlock()
            if becameAudible {
                let duration=Int((end-(cancelledAt>0 ? cancelledAt:begin))*1000)
                let wait=Int((released-begin)*1000),hal=Int((end-released)*1000)
                Self.timing.debug("restore wifi=\(wifi,privacy:.public) ack=\(ack,privacy:.public) wait=\(wait,privacy:.public) hal=\(hal,privacy:.public) total=\(duration,privacy:.public) stage=\(phase,privacy:.public)")
            }
        }
        func prepare() throws {
            guard valid(),PlaybackScan.speakerUID==speaker else{throw AudioIssue.unavailable}
            do{
                try source.start(speaker:speaker)
                phase="signal"
                guard try source.canHearSource(whileValid:valid,onWaiting:onWaiting) else{
                    phase="quiet";throw AudioIssue.silence
                }
                prepared=elapsed();phase="receiver"
            }catch let error as TapFailure{
                throw error.mayRequireGrant ? AudioIssue.authorization:AudioIssue.unavailable
            }
        }
        func stream(_ send:(Data)->Bool) throws {
            opened=elapsed();phase="silent-ack"
            guard valid(),PlaybackScan.speakerUID==speaker,
                  send(Data(repeating:0,count:AudioWire.bytes)),valid(),
                  source.beginForwarding() else{throw AudioIssue.output}
            accepted=elapsed();phase="tap-arm"
            var lastPacket=now
            var announced=false,hasSound=false,zeros=0,checked=0
            while valid(){
                let packet:Data?
                do {packet=try source.take()}
                catch TapInterruption.silence {phase="quiet";throw AudioIssue.silence}
                catch TapInterruption.switchFailed {phase="tap-switch";throw AudioIssue.unavailable}
                catch {phase="tap-format";throw AudioIssue.unavailable}
                guard let frame=packet else{
                    guard now-lastPacket<0.45 else{phase="tap-stall";throw AudioIssue.unavailable}
                    Thread.sleep(forTimeInterval:0.002)
                    continue
                }
                lastPacket=now
                if !announced || checked>=25 {
                    guard PlaybackScan.speakerUID==speaker else{phase="output-change";throw AudioIssue.unavailable}
                    if announced || frame.contains(where:{$0 != 0}) {
                        guard source.exclusivelyRouted else{phase="tap-mute";throw AudioIssue.unavailable}
                    }
                    checked=0
                }
                guard valid() else{return}
                guard send(frame) else{if valid(){phase="delivery"};throw AudioIssue.output}
                checked+=1
                if !announced {
                    if frame.contains(where:{$0 != 0}) {hasSound=true}
                    if hasSound,wireless?.confirmed(ticket) ?? true {
                        announced=true;becameAudible=true;phase="playing"
                        let ready=elapsed()
                        Self.timing.debug("start wifi=\(wifi,privacy:.public) signal=\(prepared,privacy:.public) receiver=\(opened,privacy:.public) silence=\(accepted,privacy:.public) total=\(ready,privacy:.public)")
                        onReady()
                    }else{zeros+=1;if zeros>=150{phase="quiet";throw AudioIssue.silence}}
                }
            }
        }
        if let wireless {
            guard wireless.supported else{throw AudioIssue.receiver}
            try prepare()
            defer{finish{wireless.stop(ticket,wait:true)}}
            guard wireless.open(ticket,valid:valid) else{throw AudioIssue.output}
            try stream{wireless.write($0,ticket:ticket,valid:valid)}
        }else{
            try withReceiver(prepare:prepare){wire in
                defer{finish{wire.finishPlayback()};source.stop()}
                try stream(wire.write)
            }
        }
    }
}
