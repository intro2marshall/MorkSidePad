import Foundation

/// Telemetry only. No file paths, screen contents or coordinates cross the
/// process boundary. Nothing received here can change a setting or send input.
struct StreamStats:Equatable {
    static let name=Notification.Name("local.padside.xiaomi6pro.stream-rate")
    let frames:Int
    let bytes:Int
    let drops:Int
    // Latest non-overlapping receiver window. A missing sample is unknown,
    // distinct from zero frames. Android versions before 14 may omit callbacks.
    var viewport:[Int]=[]
    var presentation:[Int]=[]
    var fps:Double {Double(frames)/2}
    var mbps:Double {Double(bytes)*4/1_000_000}
    static func publish(frames:Int,bytes:Int,drops:Int,viewport:[Int]=[],presentation:[Int]=[]) {
        DistributedNotificationCenter.default().postNotificationName(name,object:String(getpid()),
            userInfo:["frames":frames,"bytes":bytes,"drops":drops,"viewport":viewport,"presentation":presentation],deliverImmediately:true)
    }
    static func read(_ notification:Notification,pid:pid_t)->Self? {
        guard pid>1,notification.object as? String==String(pid),
              let data=notification.userInfo,
              let frames=data["frames"] as? Int,(0...600).contains(frames),
              let bytes=data["bytes"] as? Int,(0...1_000_000_000).contains(bytes),
              let drops=data["drops"] as? Int,(0...5000).contains(drops) else{return nil}
        var result=Self(frames:frames,bytes:bytes,drops:drops)
        if let screen=data["viewport"] as? [Int], screen.count==3,
           (320...4096).contains(screen[0]),(320...4096).contains(screen[1]),
           (70...1000).contains(screen[2]),screen[0]*screen[1]<=4096*2560 {
            result.viewport=screen
        }
        if let p=data["presentation"] as? [Int], p.count==5,(1000...5000).contains(p[0]),
           (0...p[0]/4+8).contains(p[1]),(0...5000).contains(p[2]),
           (0...p[0]).contains(p[3]),(0...p[1]).contains(p[4]) { result.presentation=p }
        return result
    }
}
