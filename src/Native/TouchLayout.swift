import AppKit

// PS23: the digitizer spans the negotiated display surface even
// when the Mac selects a different backing size. Send actual backing
// dimensions, never the global origin or an application's window list.
struct TouchLayout {
    static let menuKey="nativeMenuLens",feedbackKey="nativeTouchFeedback",pacingKey="nativePacing"
    static let scrollKey="nativeQuickScroll"
    static let defaultMenu=true,defaultFeedback=true
    static func reset(){
        let p=UserDefaults.standard
        for key in [menuKey,feedbackKey,pacingKey,scrollKey]{p.removeObject(forKey:key)}
    }
    static func read(_ target:PadTarget)->[UInt8] {
        guard let screen=target.screen else{return []}
        let p=UserDefaults.standard
        let bar=screen.frame.maxY-screen.visibleFrame.maxY
        return pack(pixels:target.pixels,desktop:target.bounds.size,bar:bar,
                    precision:p.object(forKey:menuKey) as? Bool ?? defaultMenu,
                    feedback:p.object(forKey:feedbackKey) as? Bool ?? defaultFeedback,
                    pacing:p.integer(forKey:pacingKey))
    }
    static func pack(pixels:CGSize,desktop:CGSize,bar:CGFloat,precision:Bool,feedback:Bool,pacing:Int)->[UInt8]{
        guard pixels.width.isFinite,pixels.height.isFinite,desktop.height.isFinite,
              (640...8192).contains(pixels.width),(360...8192).contains(pixels.height),
              (360...4096).contains(desktop.height),desktop.width.isFinite,desktop.width>desktop.height,
              desktop.width<=3*desktop.height,abs(pixels.width/pixels.height-desktop.width/desktop.height)<0.02 else{return []}
        let w=Int(pixels.width),h=Int(pixels.height)
        let visible=bar.isFinite && bar>=16 && bar<=56
        // PS23 carries the menu height in 1/1800 units, independent of the panel.
        let menu=precision && visible ? min(160,Int((bar*1800/desktop.height).rounded())):0
        let flavor=(0...2).contains(pacing) ? pacing:0
        let flags=flavor | (feedback ? 4:0)
        return [w>>8,w&255,h>>8,h&255,menu,flags].map{UInt8($0)}
    }
}
