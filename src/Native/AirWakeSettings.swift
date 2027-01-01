import ServiceManagement
import Combine

// Registration is per user. ServiceManagement is the sole source of truth,
// including changes made outside MorkSidePad in System Settings.
enum AirWakeService {
    static let plist="local.padside.xiaomi6pro.airwake.plist"
    static var installed:SMAppService? {
        guard #available(macOS 27.0,*),
              Bundle.main.bundleURL.standardizedFileURL.path=="/Applications/MorkSidePad.app",
              FileManager.default.isExecutableFile(atPath:Bundle.main.bundlePath+"/Contents/Helpers/PadAirWake"),
              FileManager.default.fileExists(atPath:Bundle.main.bundlePath+"/Contents/Library/LaunchAgents/"+plist)
        else{return nil}
        return .agent(plistName:plist)
    }
    static func canWake(_ status:SMAppService.Status?,paired:Bool,unlocked:Bool,otherDisplay:Bool)->Bool {
        status == .enabled && paired && unlocked && !otherDisplay
    }
}

protocol AirWakeManaging {
    var status:SMAppService.Status {get}
    func register() throws
    func unregister() async throws
}
extension SMAppService:AirWakeManaging {}

@MainActor final class AirWakeSettings:ObservableObject {
    private let service:AirWakeManaging?
    init(_ service:AirWakeManaging?=AirWakeService.installed){self.service=service;refresh()}
    @Published private(set) var status:SMAppService.Status = .notFound
    @Published private(set) var changing=false
    @Published private(set) var failed=false

    func refresh(){status=service?.status ?? .notFound}
    func setEnabled(_ enabled:Bool){
        guard !changing,let service else{refresh();return}
        changing=true;failed=false
        Task { @MainActor in
            defer {changing=false;refresh()}
            do {
                if enabled {
                    if service.status == .notRegistered {try service.register()}
                }else if service.status == .enabled || service.status == .requiresApproval {
                    try await service.unregister()
                }
            } catch {
                failed=service.status != (enabled ? .enabled:.notRegistered) && !(enabled && service.status == .requiresApproval)
            }
        }
    }
}

// An app launched only for AirPlay can go away again. Give a brief display
// renegotiation time to settle and keep a manually opened app under user control.
final class AirWakeLifetime {
    private(set) var automatic:Bool
    private var pending:DispatchWorkItem?
    init(automatic:Bool){self.automatic=automatic}
    func takeOver(){
        automatic=false
        pending?.cancel();pending=nil
    }
    func observe(visible:Bool,grace:TimeInterval=12,disconnected:@escaping ()->Void){
        pending?.cancel();pending=nil
        guard automatic,!visible else{return}
        let work=DispatchWorkItem{[weak self] in
            guard let self,self.automatic else{return}
            self.pending=nil
            disconnected()
        }
        pending=work
        DispatchQueue.main.asyncAfter(deadline:.now()+grace,execute:work)
    }
}
