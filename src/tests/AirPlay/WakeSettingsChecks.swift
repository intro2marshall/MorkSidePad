import Foundation
import ServiceManagement

private final class MockService:AirWakeManaging {
    var status=SMAppService.Status.notRegistered
    var approval=false,fail=false
    var starts=0,stops=0
    func register() throws {
        starts+=1
        if fail {throw CocoaError(.fileWriteNoPermission)}
        status=approval ? .requiresApproval:.enabled
    }
    func unregister() async throws {
        stops+=1
        if fail {throw CocoaError(.fileWriteNoPermission)}
        status = .notRegistered
    }
}

@main struct WakeSettingsChecks {
    @MainActor static func main() async throws {
        let mock=MockService()
        let settings=AirWakeSettings(mock)
        func settle() async {
            while settings.changing {await Task.yield()}
        }
        settings.refresh()
        precondition(mock.starts==0 && mock.stops==0 && settings.status == .notRegistered)
        mock.approval=true
        settings.setEnabled(true)
        settings.setEnabled(true)
        await settle()
        precondition(mock.starts==1 && settings.status == .requiresApproval)
        settings.setEnabled(true)
        await settle()
        precondition(mock.starts==1 && settings.status == .requiresApproval)
        settings.setEnabled(false)
        await settle()
        precondition(mock.stops==1 && settings.status == .notRegistered)
        mock.approval=false
        mock.fail=true
        settings.setEnabled(true)
        await settle()
        precondition(settings.failed && settings.status == .notRegistered)
        mock.fail=false
        settings.setEnabled(true)
        await settle()
        precondition(!settings.failed && settings.status == .enabled)
        mock.status = .requiresApproval
        settings.refresh()
        precondition(settings.status == .requiresApproval && mock.starts==3)
        mock.status = .enabled
        settings.refresh()
        mock.fail=true
        settings.setEnabled(false)
        await settle()
        precondition(settings.failed && settings.status == .enabled)
        mock.fail=false
        settings.setEnabled(false)
        await settle()
        precondition(!settings.failed && settings.status == .notRegistered && mock.stops==3)
        print("PASS simulated per-user opt-in, duplicate actions, deny, approve, external revocation, cancel and failed changes")

        let states:[SMAppService.Status?]=[nil,.notFound,.notRegistered,.requiresApproval,.enabled]
        for status in states {
            for mask in 0..<8 {
                let allow=AirWakeService.canWake(status,paired:mask&1>0,unlocked:mask&2>0,otherDisplay:mask&4>0)
                precondition(allow == (status == .enabled && mask==3))
            }
        }
        print("PASS all 40 combinations of background approval, pairing, unlocked console and other pad display")

        let background=AirWakeLifetime(automatic:true),opened=AirWakeLifetime(automatic:false)
        var exits=0
        func event(_ session:AirWakeLifetime,_ visible:Bool){
            session.observe(visible:visible,grace:0.015){exits+=1}
        }
        event(opened,false)
        event(background,false)
        event(background,true)
        try await Task.sleep(nanoseconds:60_000_000)
        precondition(exits==0)
        event(background,false)
        event(background,false)
        try await Task.sleep(nanoseconds:60_000_000)
        precondition(exits==1)
        event(background,false)
        background.takeOver()
        event(background,false)
        try await Task.sleep(nanoseconds:60_000_000)
        precondition(exits==1)
        print("PASS disconnect grace, reconnect cancellation, duplicate disconnect, manual app and user takeover")
    }
}
