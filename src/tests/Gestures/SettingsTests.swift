import Foundation

@main struct TestSettings {
    static func main() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:dir)}
        var old=TouchOptions()
        old.delay = .long;old.scrollPercent=135;old.restorePointer=false;old.overview=false
        try old.save(in:dir)
        var p=TouchOptions.load(in:dir)
        precondition(p==old && p.tabletGestures==nil && !p.gesturesEnabled)
        p.gestures.enabled=true
        precondition(p.gesturesEnabled && p.restorePointer==false && p.scrollPercent==135)
        var g=p.gestures
        precondition(g.stroke(1,3) == .mission && g.stroke(2,3) == .windows)
        precondition(g.stroke(3,3) == .spaceNext && g.stroke(4,3) == .spacePrevious)
        precondition(g.stroke(5,4) == .apps && g.stroke(6,4) == .desktop)
        precondition(g.stroke(7,4) == .apps && g.stroke(5,3)==nil && g.mask==63)
        precondition(p.gestureNotice()==Data([80,83,71,49,0,63,0,0]))
        g.macEditing=true;g.macSwitcher=true
        precondition(g.stroke(5,3) == .copy && g.stroke(6,3) == .paste && g.stroke(7,4) == .switcher)
        for f in GestureOptions.Fingers.allCases {
            g.spaces=f;g.up=f;g.down=f
            for n in 3...4 {
                for code in 1...4 {precondition((g.stroke(code,n) != nil) == (n==f.rawValue))}
            }
        }
        g.style = .pad
        precondition(g.stroke(3,3) == .undo && g.stroke(4,3) == .redo)
        precondition(g.stroke(5,3) == .copy && g.stroke(6,3) == .paste)
        precondition(g.stroke(3,4) == .appNext && g.stroke(4,4) == .appPrevious)
        precondition(g.stroke(5,4) == .desktop && g.stroke(6,4) == nil && g.stroke(7,4) == .switcher)
        g.padEditing=false
        precondition(g.stroke(3,3)==nil && g.resolve(10,10,1)==nil)
        g.padEditing=true;g.enabled=false
        precondition(g.mask==0 && g.resolve(10,7,1)==nil)
        g.enabled=true;p.gestures=g;try p.save(in:dir)
        precondition(p==TouchOptions.load(in:dir))
        p.mode = .off
        precondition(!p.gesturesEnabled && p.gestureNotice().suffix(4)==Data(repeating:0,count:4))
        var valid=0
        for kind in [9,10] {
            for id:UInt8 in 0...255 {
                for count:UInt8 in 0...10 {
                    let body=Data([UInt8(kind),id,count,10,11,12,13])
                    guard case .touch(let t)=try parseIncoming(type:3,payload:body) else{fatalError()}
                    precondition(t.x==2571 && t.y==3085)
                    let allowed=GestureOptions.valid(t.action,t.pointerId,t.pointerCount)
                    if allowed {valid+=1}
                    if let action=g.resolve(t.action,t.pointerId,t.pointerCount) {
                        precondition(allowed && action.bit & g.mask != 0)
                    }
                }
            }
        }
        precondition(valid==27 && g.stroke(8,3) == .undo && g.stroke(8,4)==nil)
        print("PASS old settings, Mac/iPad bindings, 5632 wire combinations and disabled actions")
    }
}
