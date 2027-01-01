import AppKit
import Darwin

/// The bundle constraint covers Launch Services. The advisory lock also covers
/// direct executable starts, simultaneous opens and copies at different paths.
/// The OS releases the lock on exit. No PID file is used as a lock.
enum Instance {
    static let focus=Notification.Name("local.padside.xiaomi6pro.show-settings")
    private static var descriptor:Int32 = -1
    static func enter(focusExisting:Bool=true) -> Bool {
        let dir=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PadSide")
        do {try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
        catch {fputs("Cannot create the PadSide support directory.\n",stderr);exit(1)}
        let fd=open(dir.appendingPathComponent("controller.lock").path,O_CREAT|O_RDWR|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else{fputs("Cannot open PadSide lock.\n",stderr);exit(1)}
        if flock(fd,LOCK_EX|LOCK_NB)==0 {
            descriptor=fd
            return true
        }
        let code=errno
        close(fd)
        guard code==EAGAIN || code==EWOULDBLOCK else {exit(1)}
        if focusExisting {
            DistributedNotificationCenter.default().postNotificationName(focus,object:nil,userInfo:nil,deliverImmediately:true)
        }
        return false
    }
}
