import CoreGraphics
import Foundation

typealias CGDirectDisplayID=UInt32
enum Result {case success,failed}
enum Scope {case forSession}
class CGDisplayMode {}
class CGDisplayConfigRef {var master:UInt32?;var origin:CGPoint?;var mode=false}
var modeCalls=0,modeCommits=0,changeDuringMode=false
func CGConfigureDisplayWithDisplayMode(_ config:CGDisplayConfigRef,_ id:UInt32,_ mode:CGDisplayMode,_ options:CFDictionary?)->Result {
    precondition(id==2 && id != primary && master==0 && online && serial==0x06060307)
    modeCalls+=1;config.mode=true
    if changeDuringMode {primary=id}
    return reject ? .failed:.success
}
let kCGNullDirectDisplay:UInt32=0
var primary:UInt32=1,master:UInt32=0,serial:UInt32=0x06060307
var reject=false,failure=false,online=true,cancelled=0
var origin=CGPoint(x:-1800,y:239)
func CGMainDisplayID()->UInt32 {primary}
func CGDisplayIsMain(_ id:UInt32)->Int {id==primary ? 1:0}
func CGDisplayIsOnline(_ id:UInt32)->Int {id==1 || id==2 && online ? 1:0}
func CGDisplayIsBuiltin(_ id:UInt32)->Int {id==1 ? 1:0}
func CGDisplayVendorNumber(_ id:UInt32)->Int {id==2 ? 0x4d45:0}
func CGDisplayModelNumber(_ id:UInt32)->Int {id==2 ? 0x0606:0}
func CGDisplaySerialNumber(_ id:UInt32)->UInt32 {serial}
func CGDisplayIsActive(_ id:UInt32)->Int {id==2 && master != 0 ? 0:1}
func CGDisplayIsInMirrorSet(_ id:UInt32)->Int {master != 0 && (id==2 || id==master) ? 1:0}
func CGDisplayMirrorsDisplay(_ id:UInt32)->UInt32 {id==2 ? master:0}
var width=1800
func CGDisplayBounds(_ id:UInt32)->CGRect {CGRect(origin:origin,size:CGSize(width:width,height:1125))}
func CGBeginDisplayConfiguration(_ config:inout CGDisplayConfigRef?)->Result {
    config=CGDisplayConfigRef();return .success
}
func CGCancelDisplayConfiguration(_ config:CGDisplayConfigRef){cancelled+=1}
func CGConfigureDisplayMirrorOfDisplay(_ config:CGDisplayConfigRef,_ id:UInt32,_ source:UInt32)->Result {
    precondition(id==2 && (source==1 || source==0))
    config.master=source;return reject ? .failed:.success
}
func CGConfigureDisplayOrigin(_ config:CGDisplayConfigRef,_ id:UInt32,_ x:Int32,_ y:Int32)->Result {
    precondition(id==2 && master==0)
    config.origin=CGPoint(x:Int(x),y:Int(y));return .success
}
@discardableResult func CGCompleteDisplayConfiguration(_ config:CGDisplayConfigRef,_ scope:Scope)->Result {
    if failure{return .failed}
    if config.mode{modeCommits+=1}
    if let m=config.master {master=m;origin = .zero}
    if let p=config.origin {origin=p}
    return .success
}

let tabletMode=CGDisplayMode()
func configureTablet(_ id:UInt32)->Bool {PadMirror.setTabletMode(tabletMode,on:id)}
precondition(!configureTablet(0) && !configureTablet(1) && !configureTablet(55))
primary=3;precondition(!configureTablet(1));primary=2;precondition(!configureTablet(2));primary=1
serial=7;precondition(!configureTablet(2));serial=0x06060307
online=false;precondition(!configureTablet(2));online=true
master=1;precondition(!configureTablet(2));master=0
precondition(modeCalls==0 && modeCommits==0)
changeDuringMode=true;precondition(!configureTablet(2));changeDuringMode=false;primary=1
reject=true;precondition(!configureTablet(2));reject=false
precondition(cancelled==2 && modeCommits==0)
cancelled=0
precondition(configureTablet(2) && modeCalls==3 && modeCommits==1)
print("PASS mode writes limited to the active MorkSidePad extension, including a primary change before commit")
precondition(PadMirror(0)==nil && PadMirror(1)==nil && PadMirror(55)==nil)
primary=3;precondition(PadMirror(2)==nil);primary=1
serial=0;precondition(PadMirror(2)==nil);serial=0x06060307
online=false;precondition(PadMirror(2)==nil);online=true
var pair=PadMirror(2)!
reject=true;precondition(!pair.enter() && cancelled==1 && master==0);reject=false
failure=true;precondition(!pair.enter() && master==0);failure=false
for _ in 0..<30 {
    precondition(pair.enter() && pair.valid && master==1 && PadMirror(2)==nil)
    precondition(PadMirror.target(2)==nil)
    PadMirror.select(pair)
    precondition(PadMirror.target(2)==1 && PadMirror.target(1)==nil && PadMirror.target(3)==nil)
    primary=3;precondition(PadMirror.target(2)==nil);primary=1
    width=1600;precondition(!pair.valid && PadMirror.target(2)==nil);width=1800
    serial=123;precondition(PadMirror.target(2)==nil);serial=0x06060307
    PadMirror.select(nil)
    precondition(pair.leave() && !pair.valid && master==0 && origin==pair.origin)
}
origin=CGPoint(x:2700,y:160);precondition(pair.leave() && origin.x==2700)
let receipt=ModeReceipt()
receipt.arm(2,mirrored:true,result:1)
precondition(receipt.take(1)==nil && receipt.take(2)==Data([0x8c,0,0,0,2,1,1]) && receipt.take(2)==nil)
receipt.arm(3,mirrored:false,result:3)
precondition(receipt.take(2)==nil && receipt.take(3)==Data([0x8c,0,0,0,2,0,3]))
print("PASS one-shot keyframe receipts, wrong and duplicate connection rejected, manual position survives release")
master=3
precondition(!pair.leave() && master==3)
print("PASS simulated CG pair identity, external primary, permission failure, topology drift, 30 duplicate/extend transitions, saved origin, unrelated mirror left intact")

var mapped=0
for source in [CGSize(width:1470,height:956),CGSize(width:1920,height:1080),CGSize(width:1440,height:900)] {
    for (w,h) in [(2880,1800),(1800,2880)] {
        let fit=MirrorFit(source:source,width:w,height:h)!
        let rect=fit.rect
        func make(_ x:Int,_ y:Int,_ action:Int=0)->Touch {
            Touch(action:action,pointerId:0,pointerCount:action==4 ? 2:1,x:x,y:y)
        }
        precondition(CGRect(origin:.zero,size:fit.size).contains(rect))
        for n in [rect.width,rect.height,rect.origin.x,rect.origin.y]{precondition(Int(n)%2==0)}
        if rect.minY>0 || rect.minX>0 {precondition(fit.map(make(0,0))==nil)}
        precondition(fit.map(make(1,2,4))?.x==1 && fit.map(make(1,2,3))?.y==2)
        for x in stride(from:0,through:65535,by:1000){
            for y in stride(from:0,through:65535,by:1000){
                guard let m=fit.map(make(x,y)) else{continue}
                let u=rect.minX+CGFloat(m.x)*rect.width/65535,v=rect.minY+CGFloat(m.y)*rect.height/65535
                precondition(abs(u-CGFloat(x)*fit.size.width/65535)<0.03)
                precondition(abs(v-CGFloat(y)*fit.size.height/65535)<0.03)
                mapped+=1
            }
        }
    }
}
precondition(mapped>10000)
print("PASS \(mapped) inverse touch samples, portrait and landscape, 3 Mac ratios, bars excluded, two-finger detail and cancel unchanged")
