
// Appended to Transfer.swift in the offline build. No Accessibility
// elements, windows, private frameworks or hardware are opened by this test.
private struct NSRunningApplication {
    let isHidden=false, isTerminated=false
    let activationPolicy=NSApplication.ActivationPolicy.regular
    init?(processIdentifier:pid_t){}
}
struct WindowKey:Hashable {let pid:pid_t;let number:UInt32}
struct VisibleWindow {
    let key:WindowKey
    let frame:CGRect
    static func list(restrictTo:pid_t?)->[VisibleWindow] {
        precondition(restrictTo==nil && !Thread.isMainThread)
        return WindowAX.items.map{VisibleWindow(key:$0.key,frame:$0.frame)}
    }
}
final class AXUIElement:NSObject {
    let key:WindowKey
    var frame:CGRect
    var ordinary=true,movable=true
    init(_ id:UInt32,_ rect:CGRect){
        key=WindowKey(pid:811,number:id);frame=rect
    }
}
func AXIsProcessTrusted()->Bool{PadScreens.authorized}
func AXUIElementSetMessagingTimeout(_ w:AXUIElement,_ time:Double){}
func AXUIElementCopyAttributeValue(_ w:AXUIElement,_ key:CFString,_ ref:inout CFTypeRef?)->AXError{.invalidUIElement}
func CGMainDisplayID()->UInt32{PadScreens.route.main.id}
func CGDisplayIsActive(_ id:UInt32)->Int{1}
func CGDisplayIsInMirrorSet(_ id:UInt32)->Int{0}
func CGDisplayBounds(_ id:UInt32)->CGRect{PadScreens.screens.first{$0.id==id}!.bounds}
enum SpacesGuard {static func mayConflict()->Bool{true}}
final class GestureSource {
    init(onSwipe:@escaping (Bool)->Void){}
    func start()->String?{fatalError("trackpad must remain disabled")}
    func stop(){}
}

enum PadScreens {
    static func display(_ id:UInt32,_ x:Int,_ y:Int,_ w:Int,_ h:Int)->Display{
        let r=CGRect(x:x,y:y,width:w,height:h)
        return Display(id:id,bounds:r,usable:r.insetBy(dx:0,dy:20))
    }
    static let external=display(1,0,0,1600,900)
    static let mac=display(2,-1440,0,1440,900)
    static let pad=display(3,-1440,900,1024,640)
    static let screens=[external,mac,pad]
    static var route=Layout(main:external,pad:pad,others:[mac])
    static var live=true,authorized=true,unlocked=true
    static func tablet()->Layout?{live ? route.forTablet{$0==mac.id}:nil}
    static func current()->Layout?{live ? route:nil}
    static func tabletReady(_ layout:Layout,primary:UInt32)->Bool{
        primary==route.main.id && layout==tablet() && unlocked
    }
}
enum WindowAX {
    static var items=[AXUIElement]()
    static var beforeWrite:(()->Void)?
    static var afterWrite:(()->Void)?
    static var count=0
    static func app(_ pid:pid_t)->AXUIElement {items[0]}
    static func value(_ w:AXUIElement,_ name:String)->CFTypeRef?{
        precondition(name==kAXWindowsAttribute,"must use all windows, never the focused one")
        return items as NSArray
    }
    static func ordinary(_ w:AXUIElement)->Bool{w.ordinary}
    static func settable(_ w:AXUIElement,_ name:String)->Bool{w.movable}
    static func rect(_ w:AXUIElement)->CGRect?{w.frame}
    static func matches(_ w:AXUIElement,in visible:[VisibleWindow])->VisibleWindow?{
        visible.first{$0.key==w.key}
    }
    static func close(_ a:CGRect,_ b:CGRect,tolerance:CGFloat=1)->Bool{a==b}
    static func move(_ w:AXUIElement,from old:CGRect,to target:CGRect,layout:Layout,
                     destination:Display,resizable:Bool,whileAllowed:(()->Bool)?=nil)->CGRect?{
        precondition(w.ordinary && w.movable && layout==PadScreens.tablet())
        precondition(destination.id != PadScreens.external.id && layout.owner(of:target)==destination.id)
        beforeWrite?()
        guard whileAllowed?()==true else{return nil}
        w.frame=target
        count+=1
        afterWrite?()
        return target
    }
}
@main enum TabletTests {
    static let controller=FlickController()
    static func run(_ toPad:Bool,_ expected:UInt8,during:(()->Void)?=nil){
        var replies=[UInt8]()
        controller.tabletMove(toPad:toPad){
            precondition(Thread.isMainThread && replies.isEmpty)
            replies.append($0)
        }
        during?()
        let end=Date().addingTimeInterval(3)
        while replies.isEmpty && Date()<end {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        precondition(replies==[expected],"expected \(expected), got \(replies)")
        precondition(!controller.enabled && controller.scope == .current)
    }
    static func main(){
        // Volatile registration for this fixture process only.
        UserDefaults.standard.register(defaults:["swipe.enabled":false,"swipe.scope":1])
        run(true,7)
        controller.enterFixture()
        let layout=PadScreens.tablet()!
        precondition(layout.main==PadScreens.mac && layout.pad==PadScreens.pad && layout.side==nil)
        precondition(layout.others==[PadScreens.external])
        precondition(PadScreens.route.forTablet{_ in false}==nil)
        precondition(PadScreens.route.forTablet{_ in true}==nil)
        precondition(PadScreens.route.forTablet{$0==1}==PadScreens.route)
        PadScreens.live=false;run(true,7);PadScreens.live=true
        PadScreens.unlocked=false;run(false,7);PadScreens.unlocked=true
        PadScreens.authorized=false;run(true,5);PadScreens.authorized=true
        controller.sync(ready:true,changing:true);run(false,6)
        controller.sync(ready:true,changing:false)
        run(false,2)
        print("PASS unsupported, locked, unauthorized, busy and empty; fixed built-in route with external primary")

        let a=AXUIElement(1,CGRect(x:-1360,y:40,width:1320,height:790))
        let b=AXUIElement(2,CGRect(x:-1300,y:150,width:420,height:340))
        let extra=AXUIElement(3,CGRect(x:8,y:54,width:480,height:405))
        let old=AXUIElement(4,CGRect(x:-1120,y:1070,width:450,height:280))
        let modal=AXUIElement(5,CGRect(x:-1200,y:1120,width:480,height:305));modal.ordinary=false
        WindowAX.items=[a,b,extra,old,modal]
        let original=WindowAX.items.map{$0.frame}
        run(true,1)
        precondition(WindowAX.count==2 && extra.frame==original[2] && old.frame==original[3])
        precondition(a.frame.width<original[0].width)
        run(true,2)
        let fresh=AXUIElement(6,CGRect(x:-1340,y:1020,width:540,height:430))
        WindowAX.items.append(fresh)
        let onPad=WindowAX.items.map{$0.frame}
        run(false,1)
        precondition(WindowAX.count==6 && a.frame==original[0] && b.frame==original[1])
        precondition(layout.owner(of:old.frame)==layout.main.id && layout.owner(of:fresh.frame)==layout.main.id)
        precondition(extra.frame==original[2] && modal.frame==original[4])
        run(true,1)
        precondition(WindowAX.items.map{$0.frame}==onPad)
        print("PASS all ordinary windows, original and new pad windows, modal and third screen untouched, exact round trips")
        a.movable=false
        run(false,8)
        run(false,3)
        a.movable=true
        run(false,1)
        let before=WindowAX.count
        let pause=DispatchSemaphore(value:0),resume=DispatchSemaphore(value:0)
        WindowAX.beforeWrite={pause.signal();precondition(resume.wait(timeout:.now()+2) == .success)}
        run(true,7){
            precondition(pause.wait(timeout:.now()+2) == .success)
            run(false,6)
            controller.endConnection()
            resume.signal()
        }
        precondition(WindowAX.count==before && !controller.busy)
        WindowAX.beforeWrite=nil
        WindowAX.afterWrite={PadScreens.unlocked=false}
        run(true,8)
        precondition(WindowAX.count==before+1 && !controller.busy)
        print("PASS restricted windows, cancellation on disconnect, lock mid-batch, one main-thread callback, trackpad settings untouched")
    }
}
