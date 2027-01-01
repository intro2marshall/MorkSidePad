#if MOBILE_KEYBOARD_TRIAL
// Used only by the disposable-device fixture. Never read titles, draft text or
// fields from another process. Only return a point on the verified visible board.
private extension Fixture {
    func checkBoard(_ cmd:String) {
        let apps=NSRunningApplication.runningApplications(withBundleIdentifier:"local.padside.xiaomi6pro")
        guard apps.count==1,let host=apps.first,host.bundleURL?.path=="/Applications/MorkSidePad.app" else{report("UNSAFE");return}
        let screenRect=CGDisplayBounds(display)
        guard let all=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
              as? [[String:Any]] else{report("UNSAFE");return}
        for row in all {
            guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==host.processIdentifier,
                  let data=row[kCGWindowBounds as String] as? NSDictionary,let rect=CGRect(dictionaryRepresentation:data),
                  let id=(row[kCGWindowNumber as String] as? NSNumber)?.intValue,
                  abs(rect.minX-screenRect.minX)<2,abs(rect.width-screenRect.width)<2,
                  rect.height>screenRect.height*0.41,rect.height<screenRect.height*0.65,
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue==NSWindow.Level.popUpMenu.rawValue,
                  screenRect.intersects(rect) else{continue}
            let top=(rect.minY-screenRect.minY)*720/screenRect.height
            let height=rect.height*720/screenRect.height
            if cmd=="board" {
                report("BOARD \(Int(top.rounded())) \(Int(height.rounded()))")
                return
            }
            let argv=cmd.split(separator:" ")
            guard argv.count==3,let x=Int(argv[1]),let y=Int(argv[2]),
                  (0..<2880).contains(x),(0..<1800).contains(y) else{break}
            let pos=CGPoint(x:screenRect.minX+CGFloat(x)*screenRect.width/2880,
                            y:screenRect.minY+CGFloat(y)*screenRect.height/1800)
            let cocoa=CGPoint(x:pos.x,y:CGDisplayBounds(CGMainDisplayID()).height-pos.y)
            guard rect.contains(pos) else{report("NOT_WITHIN");return}
            guard NSWindow.windowNumber(at:cocoa,belowWindowWithWindowNumber:0)==id else{report("COVERED");return}
            report("KEY")
            return
        }
        report(cmd=="board" ? "NONE":"MISSING")
    }
}
#endif
