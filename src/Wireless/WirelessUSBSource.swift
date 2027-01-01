import Foundation

/// The exact, already-rendered USB source before releasing a Xiaomi navigation
/// lease. No new tunnel, receiver launch or credential access during this check.
struct WirelessUSBSource {
    let link:USBLink
    let hostPort:UInt16
    let transportID:UInt64
    init?(_ link:USBLink?,hostPort:UInt16,tabletID:UInt64?){
        guard let link,let id=link.transportID,id>0,id==tabletID,
              hostPort>1024,link.viewerPort>1024,!link.reverseName.isEmpty,
              link.transport?.isRunning != false else{return nil}
        self.link=link
        self.hostPort=hostPort
        transportID=id
    }
    func matches(_ other:USBLink?,hostPort:UInt16,tabletID:UInt64?)->Bool {
        guard let other else{return false}
        return hostPort==self.hostPort && other.transportID==transportID && tabletID==transportID &&
            other.viewerPort==link.viewerPort && other.reverseName==link.reverseName &&
            other.transport===link.transport && link.transport?.isRunning != false
    }

    /// The overlay can recreate the receiver after Android has acknowledged
    /// the setting. Require two successive render reports from the same viewer.
    /// All blocking checks take place off the UI and media queues.
    func rendered(until deadline:TimeInterval,valid:()->Bool)->Bool {
        func current()->Bool {
            valid() && ProcessInfo.processInfo.systemUptime<deadline && link.transport?.isRunning != false
        }
        guard current(),usbTransportID()==transportID,current(),isTablet(transportID:transportID),
              current(),Receiver.touch.verified(transportID:transportID),current(),
              hasReverse(link.reverseName,hostPort,transportID:transportID) else{return false}
        let args=["shell","am","broadcast","--receiver-registered-only",
                  "-a","local.padside.touch.CHECK_USB","-p",Receiver.touch.rawValue,
                  "--ei","port",String(link.viewerPort)]
        var prior=false
        while current(){
            let report=usb(args,timeout:1.2,transportID:transportID)
            let last=report.output.split(separator:"\n").last
            if last=="Broadcast completed: result=30" {return false}
            let displayed=report.ok && last=="Broadcast completed: result=26"
            if prior && displayed {
                return current() && Receiver.touchIsFront(transportID:transportID) && current() &&
                    hasReverse(link.reverseName,hostPort,transportID:transportID) && current() &&
                    usbTransportID()==transportID && current()
            }
            prior=displayed
            if !current() || usbTransportID() != transportID {return false}
            Thread.sleep(forTimeInterval:0.18)
        }
        return false
    }
}
