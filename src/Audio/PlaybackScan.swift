import AppKit
import CoreAudio
import Darwin

enum PlaybackScan {
    private static func property(_ object:AudioObjectID,_ key:AudioObjectPropertySelector,
                                 _ scope:AudioObjectPropertyScope=kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var a=AudioObjectPropertyAddress(mSelector:key,mScope:scope,mElement:0)
        // Device and stream properties are arrays. A truncated read must
        // never make a mixed output look like a single built-in speaker.
        var value:UInt32=0, size:UInt32=0
        guard AudioObjectGetPropertyDataSize(object,&a,0,nil,&size)==noErr,size==4,
              AudioObjectGetPropertyData(object,&a,0,nil,&size,&value)==noErr,size==4 else{return nil}
        return value
    }
    // Respect headphone, Bluetooth and external output choices. Never change the
    // system default output or its volume, including when restoring local sound.
    static var speakers:Bool {
        guard let id=property(AudioObjectID(kAudioObjectSystemObject),kAudioHardwarePropertyDefaultOutputDevice),
              id != 0,property(id,kAudioDevicePropertyTransportType)==kAudioDeviceTransportTypeBuiltIn,
              property(id,kAudioDevicePropertyMute,kAudioObjectPropertyScopeOutput) != 1 else{return false}
        if let level=property(id,kAudioDevicePropertyVolumeScalar,kAudioObjectPropertyScopeOutput),
           Float(bitPattern:level)<=0 {return false}
        if let source=property(id,kAudioDevicePropertyDataSource,kAudioObjectPropertyScopeOutput) {
            return source == 0x6973706b || source == 0x73706b72 // 'ispk' or 'spkr'
        }
        guard let stream=property(id,kAudioDevicePropertyStreams,kAudioObjectPropertyScopeOutput),
              let terminal=property(stream,kAudioStreamPropertyTerminalType) else{return false}
        return terminal==0x301 || terminal==kAudioStreamTerminalTypeSpeaker
    }

    static var speakerUID:String? {
        guard speakers,let device=property(AudioObjectID(kAudioObjectSystemObject),kAudioHardwarePropertyDefaultOutputDevice),
              let stream=property(device,kAudioDevicePropertyStreams,kAudioObjectPropertyScopeOutput),stream != 0
              else{return nil}
        var address=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyDeviceUID,
            mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var result:Unmanaged<CFString>?
        var size=UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device,&address,0,nil,&size,&result)==noErr,
              let uid=result?.takeRetainedValue() as String?,!uid.isEmpty else{return nil}
        return uid
    }
    static func hasOutput()->Bool {
        guard let device=property(AudioObjectID(kAudioObjectSystemObject),kAudioHardwarePropertyDefaultOutputDevice),
              device != 0 else{return false}
        // Do not inspect titles or attribute streams to a particular window.
        // This only gates startup. The device-scoped tap covers new sources too.
        return ProcessTap.playingProcesses().values.contains{ id in
            property(id,kAudioProcessPropertyDevices,kAudioObjectPropertyScopeOutput)==device
        }
    }
    static func focusedFrame(_ pid:pid_t)->CGRect? {
        guard pid>1 else{return nil}
        if AXIsProcessTrusted() {
            let app=AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app,0.075)
            if let object=WindowAX.value(app,kAXFocusedWindowAttribute),
               CFGetTypeID(object)==AXUIElementGetTypeID(){
                let window=object as! AXUIElement
                AXUIElementSetMessagingTimeout(window,0.075)
                if let frame=WindowAX.rect(window){return frame}
            }
        }
        // Fallback uses front-to-back order within the focused application only.
        // Finder without a focused window can mean an empty desktop.
        if NSRunningApplication(processIdentifier:pid)?.bundleIdentifier=="com.apple.finder" {return nil}
        return VisibleWindow.list(restrictTo:pid).first{ $0.frame.width>=32 && $0.frame.height>=24 }?.frame
    }
}
