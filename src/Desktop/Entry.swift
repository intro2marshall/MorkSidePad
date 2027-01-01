import AppKit
import Foundation

enum DesktopPort {
    static var event:(@convention(c) (Int32)->Void)?
    static var settingsWindow:NSWindow? {
        NSApp.windows.first{$0.title=="MorkSidePad" && $0.styleMask.contains(.titled)}
    }
    static func onMain<T>(_ operation:@MainActor ()->T)->T {
        if Thread.isMainThread {return MainActor.assumeIsolated{operation()}}
        return DispatchQueue.main.sync{MainActor.assumeIsolated{operation()}}
    }
}

@_cdecl("mork_start")
public func startController(_ callback:@escaping @convention(c) (Int32)->Void) {
    DesktopPort.onMain {
        DesktopPort.event=callback
        coordinator.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
    }
}

@_cdecl("mork_stop")
public func stopController()->Int32 {
    DesktopPort.onMain {
        guard DesktopPort.event != nil else{return 1}
        return coordinator.applicationShouldTerminate(app) == .terminateNow ? 1:0
    }
}

@_cdecl("mork_anchor")
public func anchorPanel(_ pointer:UnsafeMutableRawPointer?,_ height:Int32) {
    guard let pointer,[336,514].contains(height) else{return}
    DesktopPort.onMain {
        let panel=Unmanaged<NSWindow>.fromOpaque(pointer).takeUnretainedValue()
        let button=coordinator.item?.button?.window
        guard let screen=button?.screen ?? NSScreen.main else{return}
        let area=screen.visibleFrame
        let width:CGFloat=344
        let x=min(area.maxX-width-6,max(area.minX+6,(button?.frame.midX ?? area.maxX)-width/2))
        let top=min(area.maxY,button?.frame.minY ?? area.maxY)-5
        panel.setFrame(NSRect(x:x.rounded(),y:max(area.minY,top-CGFloat(height)),width:width,height:CGFloat(height)),display:true)
        panel.collectionBehavior.insert(.moveToActiveSpace)
        panel.level = .popUpMenu
        panel.hasShadow=true
        panel.contentView?.wantsLayer=true
        panel.contentView?.layer?.cornerRadius=16
        panel.contentView?.layer?.masksToBounds=true
        panel.backgroundColor = .clear
        panel.isOpaque=false
    }
}

// A per-call allocation avoids shared mutable return buffers during nested
// AppKit delivery. The caller must use mork_release exactly once.
@_cdecl("mork_control")
public func control(_ action:UnsafePointer<CChar>?,_ value:UnsafePointer<CChar>?)->UnsafeMutablePointer<CChar>? {
    guard let action,let value,let name=String(validatingUTF8:action),let text=String(validatingUTF8:value),
          name.utf8.count<=48,text.utf8.count<=256 else{return nil}
    return DesktopPort.onMain {
        guard DesktopPort.event != nil else{return nil}
        let result:[String:Any]
        do {
            if name != "snapshot" {try coordinator.performControl(name,text)}
            result=coordinator.viewState()
        } catch let issue as ControlIssue {
            result=["error":issue.message]
        } catch {result=["error":"无法更改此设置"]}
        guard JSONSerialization.isValidJSONObject(result),
              let bytes=try? JSONSerialization.data(withJSONObject:result),
              let json=String(data:bytes,encoding:.utf8) else{return nil}
        return strdup(json)
    }
}

@_cdecl("mork_release")
public func releaseControl(_ ptr:UnsafeMutablePointer<CChar>?){free(ptr)}
