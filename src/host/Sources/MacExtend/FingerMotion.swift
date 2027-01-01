import Foundation
import CoreGraphics

/// The receiver reports normalized points on the *tablet*, not main-display pixels.
/// All timing and gesture classification can be tested without posting an OS event.
struct FingerMotion {
    enum Intent:Equatable {
        case tap(CGPoint), context(CGPoint)
        case beginDrag(CGPoint), drag(CGPoint), endDrag(CGPoint)
        case beginPan(CGPoint), pan(CGPoint), endPan(CGPoint)
        case pinch(CGPoint,Double), turn(CGPoint,Int)
        case desktops(CGPoint,Int)
        case end
    }
    enum Stage {case idle,waiting,drag,scroll,two,zoom,rotate,three,done}
    var mode:Stage = .idle
    var direct=true
    var slop=7.0
    var start=CGPoint.zero,latest=CGPoint.zero
    var panOrigin=CGPoint.zero
    var started=0.0,lastMoved=0.0
    var velocity=CGPoint.zero
    private var sampleDelta=CGPoint.zero, sampleTime=0.0
    var dragTarget=false, catchCoast=false
    var contacts=0
    var initialVector:CGPoint?,nextVector:CGPoint?
    var emittedFactor=1.0
    
    // If the Mac pointer moved while a touch was still inside the slop,
    // only a pan sent straight to the touched window can proceed. Do not
    // turn the same contact into a click, a drag or a desktop command.
    private(set) var windowScrollOnly=false
    mutating func keepPendingPan() -> Bool {
        guard direct,mode == .waiting,contacts==1 else{return false}
        windowScrollOnly=true
        return true
    }
    var menuInterval=Self.menuDelay
    var allowMomentum=true
    var idle:Bool {mode == .idle}
    static let holdBeforeDrag=0.210
    static let menuDelay=0.560
    static let minMomentumSpeed=185.0
    static let maxMomentumSpeed=3200.0
    static let maximumMotion=0.98
    mutating func down(_ point:CGPoint,time:Double,manual:Bool,scale:Double,draggable:Bool,catching:Bool){
        mode = .waiting
        direct = !manual
        windowScrollOnly=false
        slop=max(4,scale*(manual ? 11:13))
        start=point;latest=point
        started=time;lastMoved=time
        velocity = .zero;sampleDelta = .zero;sampleTime=time
        contacts=1
        dragTarget=draggable
        catchCoast=catching
        nextVector=nil;initialVector=nil
        emittedFactor=1
    }
    mutating func expire(time:Double)->[Intent]{
        guard mode == .waiting,contacts==1,time-started>=menuInterval-0.005 else {return []}
        mode = .done
        return windowScrollOnly ? []:[.context(start)]
    }
    mutating func detail(x:Int,y:Int) {
        guard mode != .idle, abs(x-32768)<=2880, abs(y-32768)<=2880 else{return}
        nextVector=CGPoint(x:x-32768,y:y-32768)
    }
    mutating func stop(time:Double,cancelled:Bool)->[Intent] {
        let old=mode
        mode = .idle
        nextVector=nil;initialVector=nil
        var output:[Intent]=[]
        if old == .drag {output.append(.endDrag(latest))}
        if old == .scroll {
            let fast = direct && allowMomentum && !cancelled && time-lastMoved<0.084 && velocity.length>Self.minMomentumSpeed
            output.append(.endPan(fast ? velocity.limited(Self.maxMomentumSpeed):.zero))
        }
        return output
    }
    mutating func up(_ p:CGPoint,time:Double,cancelled:Bool=false)->[Intent] {
        guard mode != .idle else {return []}
        var output:[Intent]=[]
        if !cancelled {
            if mode == .waiting {
                if (p-start).length>slop {
                    output += move(p,count:1,time:time)
                }else if time-started>=menuInterval {
                    // Event delivery can lag behind the physical release.
                    // Never let an overdue press turn into an unintended tap.
                    output+=expire(time:time)
                }else if !catchCoast && !windowScrollOnly {output.append(.tap(start))}
            }else if mode == .drag && (p-latest).length>0.5 {
                latest=p;output.append(.drag(p))
            }else if mode == .scroll && contacts==1 && (p-latest).length>0.2 {
                output += move(p,count:1,time:time)
            }
        }
        output += stop(time:time,cancelled:cancelled)
        output.append(.end)
        return output
    }
    private mutating func scrollStep(_ p:CGPoint,_ time:Double) -> [Intent] {
        var delta=p-latest
        guard delta.length>0.09 else {return []}
        // A burst can contain several samples in one millisecond. Applying
        // a minimum duration to each point makes faster digitizers coast less.
        if time-lastMoved>0.09 {velocity = .zero;sampleDelta = .zero;sampleTime=time}
        if abs(delta.y)>3.8*abs(delta.x) {delta.x=0}
        if abs(delta.x)>3.8*abs(delta.y) {delta.y=0}
        sampleDelta=sampleDelta+delta
        let dt=time-sampleTime
        if dt>=0.009 {
            let speed=(sampleDelta*(1/dt)).limited(Self.maxMomentumSpeed)
            let weight=1-exp(-dt/0.028)
            velocity=velocity*(1-weight)+speed*weight
            sampleTime=time;sampleDelta = .zero
        }
        latest=p;lastMoved=time
        return [.pan(delta)]
    }
    private mutating func beginScroll(_ p:CGPoint,_ time:Double)->[Intent] {
        mode = .scroll
        latest=start;panOrigin=start
        velocity = .zero;sampleDelta = .zero;sampleTime=lastMoved
        return [.beginPan(panOrigin)]+scrollStep(p,time)
    }
    mutating func move(_ p:CGPoint,count:Int,time:Double)->[Intent] {
        guard mode != .idle,mode != .done,count>0 else{return []}
        var out:[Intent]=[]
        if count != contacts {
            if count<contacts || windowScrollOnly {
                out+=stop(time:time,cancelled:mode != .scroll)
                mode = .done;contacts=count
                return out
            }
            let pair=nextVector
            if mode == .drag || mode == .scroll {
                out+=stop(time:time,cancelled:true)
            }
            contacts=count
            latest=p;start=p;started=time;lastMoved=time
            velocity = .zero;emittedFactor=1
            if count==2{
                mode = .two
                initialVector=pair
                nextVector=nil
            } else if count==3 && direct {mode = .three}
            else {mode = .done}
            return out
        }
        defer {nextVector=nil}
        switch mode {
        case .waiting:
            if (p-start).length>slop {
                if !direct || dragTarget || time-started>=Self.holdBeforeDrag {
                    if windowScrollOnly {mode = .done;return []}
                    mode = .drag;latest=p
                    return [.beginDrag(start),.drag(p)]
                }
                return beginScroll(p,time)
            }
        case .drag:
            guard (p-latest).length>0.12 else{return []}
            latest=p
            return [.drag(p)]
        case .scroll:
            return scrollStep(p,time)
        case .two,.zoom,.rotate:
            let travel=(p-start).length
            if let u=initialVector,let v=nextVector,direct,u.length>=22,v.length>=16 {
                let angle=atan2(u.x*v.y-u.y*v.x,u.x*v.x+u.y*v.y)
                let factor=v.length/u.length
                let stretch=abs(v.length-u.length)
                if mode == .two {
                    if abs(angle)>0.17 && abs(angle)*u.length>stretch*1.5 && travel<max(12,slop*2) {mode = .rotate}
                    else if stretch>max(12,u.length*0.038) && stretch>travel*1.3 {mode = .zoom}
                }
                if mode == .zoom {
                    let ratio=factor/emittedFactor
                    guard abs(log(ratio))>0.005 else{return []}
                    emittedFactor=factor
                    return [.pinch(start,min(max(ratio,0.5),2))]
                }
                if mode == .rotate {
                    if abs(angle)>0.74 {
                        mode = .done
                        return [.turn(start,angle>0 ? 1:-1)]
                    }
                    return []
                }
            }
            if travel>(initialVector==nil ? 1.5:slop) {return beginScroll(p,time)}
        case .three:
            let d=p-start
            if d.length>max(70,slop*9) && time-started<1.1 {
                // A diagonal motion during a pinch must not open an overview.
                guard abs(d.y)>abs(d.x)*1.25 else{
                    if abs(d.x)>abs(d.y)*1.25 {mode = .done}
                    return []
                }
                mode = .done
                return [.desktops(start,d.y<0 ? 1:2)]
            }
        case .done,.idle: break
        }
        return out
    }
}
extension CGPoint {
    var length:Double {hypot(x,y)}
    static func +(_ a:CGPoint,_ b:CGPoint)->CGPoint{CGPoint(x:a.x+b.x,y:a.y+b.y)}
    static func -(_ a:CGPoint,_ b:CGPoint)->CGPoint{CGPoint(x:a.x-b.x,y:a.y-b.y)}
    static func *(_ a:CGPoint,_ b:Double)->CGPoint{CGPoint(x:a.x*b,y:a.y*b)}
    func limited(_ m:Double)->CGPoint{length>m ? self*(m/length):self}
}
