import AppKit

/// All adjustments are composited only on the tablet. Never modify display
/// gamma, the main screen, Android brightness or another utility's settings.
final class DisplayTone {
    private var panel:NSPanel?
    private var screenID:CGDirectDisplayID=0
    private var bounds=CGRect.zero
    private var previous:(Int,Int)=(100,0)
    private var observer:NSObjectProtocol?
    init(){
        observer=NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self] _ in
            self?.hide()
        }
    }
    func apply(id:CGDirectDisplayID?,brightness:Int,warmth:Int) {
        guard let id,id != CGMainDisplayID(),CGDisplayIsBuiltin(id)==0,CGDisplayIsInMirrorSet(id)==0,
              CGDisplayVendorNumber(id)==0x4d45,CGDisplayModelNumber(id)==0x0606,CGDisplaySerialNumber(id)==0x06060307,
              brightness<100 || warmth != 0,
              let s=NSScreen.screens.first(where:{ ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id }),
              !s.frame.intersects(NSScreen.screens.first(where:{ ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==CGMainDisplayID() })?.frame ?? .zero) else{hide();return}
        if let panel,panel.isVisible,screenID==id,bounds==s.frame,previous==(brightness,warmth),panel.frame==s.frame{return}
        if screenID != id || panel?.frame != s.frame {hide()}
        if panel==nil {
            let w=NSPanel(contentRect:s.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            w.setFrame(s.frame,display:false)
            w.isReleasedWhenClosed=false;w.hasShadow=false;w.isOpaque=false
            w.ignoresMouseEvents=true;w.hidesOnDeactivate=false
            w.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue+1)
            w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
            w.setAccessibilityElement(false)
            panel=w
        }
        guard let panel,panel.frame==s.frame,panel.screen==s else {hide();return}
        let light=CGFloat(min(100,max(10,brightness)))/100
        let tint=min(1,abs(CGFloat(warmth))/100)*0.30
        let opacity=max(0.001,1-light*(1-tint))
        let mix=light*tint/opacity
        let rgb:(CGFloat,CGFloat,CGFloat)=warmth>0 ? (1.0,0.53,0.12):(0.12,0.54,1.0)
        panel.backgroundColor=NSColor(srgbRed:rgb.0*mix,green:rgb.1*mix,blue:rgb.2*mix,alpha:opacity)
        if !panel.isVisible {panel.orderFrontRegardless()}
        screenID=id;previous=(brightness,warmth);bounds=s.frame
    }
    func hide(){
        panel?.orderOut(nil);panel=nil
        screenID=0;bounds = .zero
    }
    deinit{if let observer{NotificationCenter.default.removeObserver(observer)}}
}
