import AppKit

extension Coordinator {
    func installStatus(){
        // Store a position only for our own status item. Respect later moves.
        let name="PadSideControls"
        let key="NSStatusItem Preferred Position "+name
        if UserDefaults.standard.object(forKey:key)==nil {UserDefaults.standard.set(285.0,forKey:key)}
        item=NSStatusBar.system.statusItem(withLength:19)
        item.autosaveName=name
        item.isVisible=true
        guard let button=item.button else{return}
        button.title=""
        let art=StatusGlyph.image()
        let final=art.tiffRepresentation.flatMap{NSImage(data:$0)} ?? art
        final.isTemplate=true
        final.size=art.size
        button.image=final
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel("MorkSidePad 设置")
        button.toolTip="MorkSidePad"
        // macOS 27 may keep an expanded-interface session open across a
        // second status-button press. Give one object ownership of dismissal.
        button.target=self
        button.action = #selector(toggleQuick)
        button.sendAction(on:[.leftMouseUp,.rightMouseUp])
    }
    @objc func toggleQuick(){
        guard !shuttingDown else{return}
        userOpenedApp()
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control)==true {
            DesktopPort.event?(5)
        } else {
            showQuick()
        }
    }
    func showQuick(){DesktopPort.event?(2)}
    @objc func showControls(){
        guard !shuttingDown else{return}
        userOpenedApp()
        DesktopPort.event?(1)
    }
    @objc func hideControls(){
        if practice?.win.isKeyWindow==true {practice?.close()}
        else {DesktopPort.settingsWindow?.performClose(nil)}
    }
    func moveSettingsOffTablet(_ pad:NSScreen){
        guard let window=DesktopPort.settingsWindow,window.screen==pad,
              let main=NSScreen.screens.first(where:{$0 != pad}) else{return}
        let bounds=main.visibleFrame
        window.setFrameOrigin(NSPoint(x:bounds.midX-window.frame.width/2,y:bounds.midY-window.frame.height/2))
    }
}
