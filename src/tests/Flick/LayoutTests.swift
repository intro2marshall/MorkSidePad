import Foundation
import CoreGraphics

@main
struct LayoutTests {
    // Use two handles, to cover a fresh load after an earlier save. Never use
    // UserDefaults.standard or the installed controller's preferences domain.
    private static func scopeRoundTrip() -> Bool {
        let suite = "tests.padside.flick.\(UUID().uuidString)"
        guard let prefs = UserDefaults(suiteName: suite) else { return false }
        defer { prefs.removePersistentDomain(forName: suite) }
        guard Scope.load(from: prefs) == .all else { return false }
        for scope in [Scope.current, .all] {
            scope.save(to: prefs)
            guard prefs.object(forKey: "swipe.scope") as? Int == scope.rawValue,
                  let reopened = UserDefaults(suiteName: suite),
                  Scope.load(from: reopened) == scope else { return false }
        }
        prefs.set(-1, forKey: "swipe.scope")
        return Scope.load(from: prefs) == .all
    }

    static func main() {
        precondition(scopeRoundTrip(), "Scope defaults, persistence or invalid-value fallback failed")
        print("PASS default all windows, current/all persistence and invalid preference fallback")
        let mac = Display(id:1,bounds:CGRect(x:0,y:0,width:1710,height:1112),
                          usable:CGRect(x:0,y:38,width:1710,height:991))
        let extra = Display(id:3,bounds:CGRect(x:0,y:-1080,width:1920,height:1080),
                            usable:CGRect(x:0,y:-1080,width:1920,height:1080))
        var batch=WindowBatch()
        let first=Layout(main:mac,pad:extra,others:[])
        let other=Display(id:4,bounds:extra.bounds,usable:extra.usable)
        let second=Layout(main:mac,pad:other,others:[])
        precondition(!batch.resetNeeded(first) && !batch.resetNeeded(nil) && !batch.resetNeeded(first))
        precondition(!batch.resetNeeded(nil) && batch.resetNeeded(second))
        precondition(batch.resetNeeded(nil,ended:true) && !batch.resetNeeded(first))
        print("PASS window batch survives a transient gap and resets on replacement or disconnect")
        let sample = CGRect(x:434,y:160,width:1076,height:789)
        var count = 0
        for left in [false,true] {
            for size in [CGSize(width:1920,height:1200), CGSize(width:1440,height:900),
                         CGSize(width:2880,height:1800), CGSize(width:900,height:1440)] {
                for y in [-134.0,0,110] {
                    let rect = CGRect(x:left ? -size.width : mac.bounds.maxX,y:y,width:size.width,height:size.height)
                    let pad = Display(id:2,bounds:rect,usable:rect.insetBy(dx:10,dy:20))
                    let route = Layout(main:mac,pad:pad,others:[extra])
                    precondition(route.action(isLeft:left) == .send)
                    precondition(route.action(isLeft:!left) == .recall)
                    precondition(route.owner(of:extra.usable) == extra.id)
                    precondition(route.owner(of:sample) == mac.id)
                    let edge = left ? mac.bounds.minX : mac.bounds.maxX
                    let split = CGRect(x:edge - 50, y:250, width:100, height:100)
                    precondition(route.owner(of:split) == nil, "Skip equally split windows")
                    let target = Layout.map(sample, from: mac.usable, to: pad.usable, resizable: true)
                    let sent = SentPlacement(frame: target, sentAt: 1)
                    // The first window has arrived but the last one's CG frame
                    // is still on the Mac, briefly missing or across the seam.
                    precondition(!sent.settling(visible: target, at: 1))
                    for transient in [nil, sample, split] as [CGRect?] {
                        precondition(sent.settling(visible: transient, at: 1))
                        precondition(!sent.settling(visible: transient, at: 1.37))
                    }
                    precondition(!SentPlacement.leftDisplay(pad.id, layout: route, visible: sample, current: target))
                    precondition(!SentPlacement.leftDisplay(pad.id, layout: route, visible: split, current: sample))
                    precondition(!SentPlacement.leftDisplay(pad.id, layout: route, visible: sample, current: nil))
                    precondition(!SentPlacement.leftDisplay(pad.id, layout: route, visible: sample, current: extra.usable))
                    precondition(SentPlacement.leftDisplay(pad.id, layout: route, visible: sample, current: sample))
                    precondition(SentPlacement.leftDisplay(pad.id, layout: route, visible: extra.usable, current: extra.usable))
                    precondition(!SentPlacement.leftDisplay(mac.id, layout: route, visible: sample, current: sample))
                    precondition(!SentPlacement.leftDisplay(mac.id, layout: route, visible: target, current: sample))
                    precondition(SentPlacement.leftDisplay(mac.id, layout: route, visible: target, current: target))
                    precondition(route.owner(of:split.offsetBy(dx:left ? -1 : 1,dy:0)) == pad.id)
                    precondition(route.owner(of:split.offsetBy(dx:left ? 1 : -1,dy:0)) == mac.id)
                    for frame in [sample,mac.usable,CGRect(x:20,y:88,width:240,height:520),
                                  CGRect(x:470,y:269,width:1240,height:760)] {
                        let moved = Layout.map(frame,from:mac.usable,to:pad.usable,resizable:true)
                        precondition(pad.usable.contains(moved))
                        precondition(route.owner(of:moved) == pad.id)
                        precondition(moved.width <= frame.width && moved.height <= frame.height)
                        let saved = SavedPlacement(frame:frame,usable:mac.usable)
                        precondition(saved.restored(on:mac,resizable:true) == frame)
                        precondition(Layout.map(frame,from:mac.usable,to:pad.usable,resizable:false).size == frame.size)
                        count += 1
                    }
                }
            }
        }
        precondition(Layout(main:mac,pad:extra,others:[]).action(isLeft:true) == nil)
        let huge = CGRect(x:0,y:0,width:2000,height:1600)
        let saved = SavedPlacement(frame:huge,usable:huge)
        precondition(mac.usable.contains(saved.restored(on:mac,resizable:true)))
        print("PASS immediate reversal, stale or missing CG frames, bounded wait and manual moves")
        print("PASS \(count) geometry cases (left/right, offsets, HiDPI, portrait, fixed size), vertical layout, changed resolution")
    }
}
