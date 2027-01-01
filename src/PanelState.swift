import AppKit
import Combine

enum Phase {
    case offline,connecting,ready,stopping
    var label:String {
        switch self {
        case .offline:return "未连接"
        case .connecting:return "正在连接"
        case .ready:return "已连接"
        case .stopping:return "正在断开"
        }
    }
}
struct LiveStatus:Equatable {
    var phase:Phase = .offline
    var mirrored=false,wireless=false,wirelessFast=false,busy=false,enhanced=false,touchReady=false,paced=false,nativeTouch=false
    var edge=UserDefaults.standard.string(forKey:"edge") ?? "左"
    var nextRecording=true,nextInput=true
    var hz=0,scale=TabletScale.saved.rawValue
    var choices:[Int]=[]
    var physical="—",points="—",backing="—"
    var ready:Bool {phase == .ready}
    var working:Bool {phase == .connecting || phase == .stopping || busy}
    var profile:TabletScale? {TabletScale(rawValue:scale)}
    var scaleLabel:String {profile?.title ?? "自定义"}
    var scaleDetail:String {ready ? points+" 点"+(profile != nil && profile != .actual ? "  HiDPI":""):"连接后可调整"}
    var summary:String {
        if ready && mirrored{return "Wi-Fi  ·  复制 MacBook 屏幕"}
        if ready{return wireless ? "Wi-Fi  ·  \(physical)  ·  \(hz) Hz" : "USB  ·  \(physical)  ·  \(hz) Hz"}
        return phase == .offline ? "使用 USB 或已配对的无线连接":phase.label+"…"
    }
}
final class PanelState:ObservableObject {
    weak var owner:Coordinator?
    let flick = FlickController()
    let sound = AudioRouter()
    let trial=NativeTrial()
    let gestureLease=GestureLease()
    @Published var systemInput=false
    static let edges=["左","右","上","下"]
    @Published var fastWifi=UserDefaults.standard.bool(forKey:"wireless.highRefresh"){
        didSet{UserDefaults.standard.set(fastWifi,forKey:"wireless.highRefresh")}
    }
    @Published var confirmForget=false
    @Published var wireless=WirelessStatus()
    @Published var live=LiveStatus()
    @Published var air:AirPlayStatus?
    var displaying:Bool {live.ready || air != nil}
    @Published var stats:StreamStats?
    @Published var message:String?
    @Published var options=TouchOptions.load()
    @Published var brightness=100
    @Published var warmth=0
    init(){
        let d=UserDefaults.standard
        if d.object(forKey:"softwareBrightness") != nil {brightness=min(100,max(10,d.integer(forKey:"softwareBrightness")))}
        warmth=min(100,max(-100,d.integer(forKey:"softwareWarmth")))
    }
    func updateTone(){
        UserDefaults.standard.set(brightness,forKey:"softwareBrightness")
        UserDefaults.standard.set(warmth,forKey:"softwareWarmth")
        owner?.tone.apply(id:live.ready ? screenID():nil,brightness:brightness,warmth:warmth)
    }
    func resetTone(){brightness=100;warmth=0;updateTone()}
    func setTouch(_ new:TouchOptions){
        guard new != options else{return}
        do {
            try new.save()
            if new.mode != options.mode {trial.end("触控方式已更改，系统直触已停止。")}
            options=new
            owner?.publish()
            if message=="无法保存触控设置。" {message=nil}
        }catch{message="无法保存触控设置。"}
    }
}
