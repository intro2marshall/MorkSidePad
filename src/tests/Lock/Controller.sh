#!/bin/zsh
# Exercise the real Coordinator callbacks, retry timers and offline transition.
# No networking, live app startup, display changes, USB commands or processes.
set -euo pipefail
cd "${0:A:h}/../../.."
out=build/lan/lock-controller
mkdir -p "$out"
python3 - <<'PY'
from pathlib import Path
def replace_block(s,a,b,stub):
    i=s.index(a)
    return s[:i]+stub+s[s.index(b,i):]
out=Path("build/lan/lock-controller")
s=Path('src/DisplayCoordinator.swift').read_text().split('let coordinator=Coordinator()')[0]
s=replace_block(s,'@_cdecl("mork_preflight")','final class Coordinator:', '''// fixture preflight
enum DesktopPort {static var event:((Int32)->Void)?;static var settingsWindow:NSWindow?}
''')
# No real application, shell command, home-directory preference or identity
# access is needed to exercise state transitions. Unexpected use is a failure.
s=s.replace('var app:NSApplication{NSApplication.shared}', 'var app:NSApplication{fatalError("AppKit in fixture")}')
s=s.replace('FileManager.default.homeDirectoryForCurrentUser','FileManager.default.temporaryDirectory')
s=replace_block(s,'func command(', 'func usb(', '''
func command(_ exe:URL,_ args:[String],timeout:Double=9)->ResultText{fatalError("external command in fixture")}
''')
s=replace_block(s,'func touchAllowed()', 'let airWakeLaunch=', '''
func touchAllowed()->Bool{false}
func requestTouch(){fatalError("permission request in fixture")}
''')
peer=Path('src/Wireless/LANPeer.swift').read_text()
peer=replace_block(peer,'enum PairIdentity {','struct LANPeer:', '''
enum PairIdentity {
    static func signChallenge(_ data:Data,active:()->Bool)throws->Data{fatalError("identity in fixture")}
    static func publicPoint(active:()->Bool)throws->Data{fatalError("identity in fixture")}
    static func approveEnrollment(_ evidence:Data,active:()->Bool)throws->Data{fatalError("identity in fixture")}
}
''')
assert 'SecItemCopyMatching' not in peer and 'SecItemAdd' not in peer
(out/'LANPeer.swift').write_text(peer)
trial=Path('src/Native/NativeTrial.swift').read_text()
assert 'remembered=RememberedPad.read() != nil' in trial
(out/'NativeTrial.swift').write_text(trial.replace('remembered=RememberedPad.read() != nil','remembered=false'))
state=Path('src/PanelState.swift').read_text()
assert 'options=TouchOptions.load()' in state
(out/'PanelState.swift').write_text(state.replace('options=TouchOptions.load()','options=TouchOptions()'))
s=replace_block(s,'    func beginWatching()', '    func check(){','''    var published=[Phase]()
    func beginWatching(){phase = .ready;publish()}
    func publish(){published.append(phase)}
''')
s=replace_block(s,'        let p=worker,id=firstPID', '                self.worker=nil;', '''        DispatchQueue.main.async { [self] in
''')
s=s.replace('                else{self.publish();self.listenForUnlock()}\n            }\n        }','                else{self.publish();self.listenForUnlock()}\n        }')
s=replace_block(s,'func firstProcess(', 'func touchAllowed(', 'func firstProcess(_ id:Int32,_ port:UInt16)->Bool{fatalError()}\n')
s=replace_block(s,'    func prepare() {','    func waitForListener(', """
    func prepare(){
        guard let paired=fixturePeer else{fatalError()}
        port=51000;worker=Process()
        startWirelessStream(paired)
    }
""")
assert 'Instance.enter' not in s and 'app.run()' not in s and 'Darwin.kill' not in s
assert 'NSApplication.shared' not in s and 'try p.run()' not in s
(out/'main.swift').write_text(s)
s=Path('src/Wireless/LANClient.swift').read_text()
s=replace_block(s,'        lock.lock()\n        defer { lock.unlock() }\n        let old = run','    func stop(afterClose:','''        calls+=1
        sentResume=resumeID
        emit=event
    }
    var sentResume:Data?
    var calls=0
    var emit:((LANEvent)->Void)?
''')
(out/'LANClient.swift').write_text(s)
s=Path('src/Wireless/WirelessUnlock.swift').read_text()
s=replace_block(s,'        let parameters=NWParameters.tcp','    private func finish(','''        onResult=result
    }
    func sample(_ endpoint:NWEndpoint){
        if matches(endpoint){finish(true)}
    }

''')
assert 'search.start(' not in s
(out/'WirelessUnlock.swift').write_text(s)
s=Path('src/Wireless/WirelessControl.swift').read_text()
s=s.replace('LANPeer.saved','fixturePeer').replace('AirDisplay.screens().isEmpty','!fixtureAirPlay').replace('screenID()==nil','true')
s=s.replace('NativeTrial.consoleReady','fixtureConsole')
s=s.replace('screenID() != nil','true')
s=s.replace('model.gestureLease.hasSession','fixtureLeaseActive')
s=s.replace('model.gestureLease.releaseForWiFi(','fixtureLeaseRelease(')
s=s.replace('source.rendered(', 'fixtureRecreated(').replace('$0.rendered(', 'fixtureRecreated(')
s=s.replace('LANPeer.pair(', 'fixturePair(').replace('try peer.save()', 'fixtureSave(peer)')
s=s.replace('deadline:.now()+16)', 'deadline:.now()+0.25)')
assert all(unsafe not in s for unsafe in ['LANPeer.pair(', 'peer.save()', '.rendered(', 'releaseForWiFi('])

s=s.replace('AirDisplay.current()==nil','true').replace('NativeTrial.consoleReady','true').replace('CGDisplayIsAsleep(CGMainDisplayID())==0','true')
s=s.replace('retireTunnel(old,n)', 'precondition(n>1024 && n != 41100 && old.reverseName=="fixture")')
s=s.replace('retireTunnel(fresh,n)', 'precondition(fresh.reverseName=="fixture")')
s=s.replace('usbTransportID()', 'fixtureTransportID()')
s=s.replace('connectUSB(n,.touch,transportID:id)', 'fixtureConnect(n,.touch,transportID:id)')
s=s.replace('startConfirmedUSB(candidate,.touch,request:request)', 'fixtureRestore(candidate,.touch,request:request)')
s=s.replace('USBTablet.inspect(.touch,transportID:old.transportID)','unexpectedTablet()')
assert all(unsafe not in s for unsafe in ['usbTransportID()', 'connectUSB(', 'startConfirmedUSB(', 'USBTablet.inspect('])
s=s.replace('lanClient.beginWiredReturn()', 'Optional(LANReturnTicket())')
s=s.replace('WiredReturn.execute(n,ticket,', 'fixtureUSB(n,ticket,')
s=s.replace('queue.async {retireTunnel(prepared,n)}', 'precondition(prepared.reverseName=="fixture");self?.retired=true')
s=s.replace('self?.retired=true}\n                    self.model.message=nil','self.retired=true}\n                    self.model.message=nil')
assert 'WiredReturn.execute(' not in s and 'retireTunnel(prepared,n)' not in s
(out/'WirelessControl.swift').write_text(s)
p=out/'main.swift'
p.write_text(p.read_text().replace('    var published=', '    var retired=false\n    var published='))
PY
cat >> "$out/main.swift" <<'SWIFT'
var fixtureLeaseActive=false,fixtureMedia=true
var fixtureLeaseCompletion:((Bool)->Void)?
var fixturePaired=0
func fixtureLeaseRelease(viewer:UInt16,transportID:UInt64,completed:@escaping(Bool)->Void) {
    precondition(viewer==41101 && transportID==9)
    fixtureLeaseCompletion=completed
}
func fixtureRecreated(until:TimeInterval,valid:()->Bool)->Bool {
    valid() && fixtureMedia
}
func fixturePair(viewer:UInt16,transportID:UInt64,valid:()->Bool)throws->LANPeer {
    guard valid(),viewer==41101,transportID==9 else{throw PairError.usb}
    return peer
}
func fixtureSave(_ value:LANPeer){precondition(value.fingerprint==peer.fingerprint);fixturePaired+=1}
func fixtureTransportID()->UInt64? {9}
func fixtureConnect(_ n:UInt16,_ client:Receiver,transportID:UInt64)->USBLink? {
    precondition(transportID==9 && n != 41004)
    return USBLink(viewerPort:n,transport:nil,reverseName:"fixture",transportID:9)
}
func unexpectedTablet()->USBTablet {fatalError("cancelled USB should never start")}
func fixtureRestore(_ link:USBLink,_ client:Receiver,request:USBRequest,confirm:(Bool)->Void)->Bool {
    precondition(link.viewerPort==41005 && link.transportID==9)
    confirm(true)
    precondition(request.stopped)
    return false
}
func fixtureUSB(_ n:UInt16,_ ticket:LANReturnTicket,continuing:()->Bool,mayCommit:()->Bool)->WiredReturn.Result {
    defer{ticket.cancel()}
    let permitted=mayCommit()
    // 41000 models a late positive receipt after cancellation, 41001 a
    // different tablet. The fixture can never launch or signal a real viewer.
    if n==41001 {
        precondition(permitted)
        return .unchanged("平板不匹配。")
    }
    if n==41002 {precondition(!permitted);return .unchanged("已取消。")}
    precondition(!permitted || n==41003)
    return .accepted(USBLink(viewerPort:n,transport:nil,reverseName:"fixture",transportID:9),
                     USBTablet(name:"fixture",gestureEligible:false,panel:nil,rates:[90],code:300,busy:true,transportID:9))
}
import Network
var fixtureAirPlay=false,fixtureConsole=true
let peer=LANPeer(address:"",port:41000,fingerprint:Data(repeating:1,count:32))
var fixturePeer:LANPeer?=peer
func fixture()->Coordinator {
    let c=Coordinator()
    c.port=41000;c.worker=Process()
    c.model.wireless.step = .starting
    c.startWirelessStream(peer)
    c.lanClient.emit?(.streaming)
    precondition(c.phase == .ready && c.model.wireless.step == .live)
    return c
}
func checkOffline(_ c:Coordinator) {
    precondition(c.phase == .offline && c.model.wireless.step == .idle && c.model.message==nil)
    precondition(c.wifiRetry==nil && c.wifiExpiry==nil && c.lanRecovery.until==nil)
    precondition(!c.published.contains(.stopping) && !c.published.contains(.connecting))
}
let locked=fixture(),lost=fixture(),swapping=fixture()
locked.model.message="old warning"
locked.lanClient.emit?(.tabletLocked)
checkOffline(locked)
locked.lanClient.emit?(.ended("late eof",recoverable:true))
lost.lanClient.emit?(.ended("lost wifi",recoverable:true))
precondition(lost.model.wireless.step == .retrying && lost.wifiRetry != nil)
swapping.returnToUSB()
swapping.lanClient.emit?(.tabletLocked)
RunLoop.main.run(until:Date(timeIntervalSinceNow:0.65))
checkOffline(locked);checkOffline(swapping)
precondition(swapping.retired && !swapping.attaching && locked.lanClient.calls==1)
let mismatch=fixture()
mismatch.port=41001
mismatch.returnToUSB()
let stoppedUSB=fixture()
stoppedUSB.port=41002
stoppedUSB.returnToUSB()
stoppedUSB.stopConnection()
stoppedUSB.lanClient.emit?(.ended("late eof",recoverable:true))
let acceptedUSB=fixture()
acceptedUSB.port=41003
acceptedUSB.returnToUSB()
RunLoop.main.run(until:Date(timeIntervalSinceNow:0.12))
precondition(mismatch.model.wireless.step == .live && mismatch.model.message?.contains("仍在使用无线连接")==true)
precondition(!mismatch.attaching && mismatch.link==nil && mismatch.lanClient.calls==1 && mismatch.wifiRetry==nil)
precondition(stoppedUSB.phase == .offline && !stoppedUSB.attaching && stoppedUSB.link==nil)
precondition(stoppedUSB.unlockWait==nil && stoppedUSB.wifiRetry==nil && stoppedUSB.model.message==nil)
precondition(!acceptedUSB.attaching && acceptedUSB.phase == .ready && acceptedUSB.model.wireless.step == .idle)
precondition(acceptedUSB.link?.transportID==9 && acceptedUSB.usbTablet?.transportID==9 && acceptedUSB.verifiedConnection)
print("PASS mismatched USB keeps Wi-Fi, user stop beats late EOF, accepted USB reuses the current host")
for port:UInt16 in [41004,41005,41006] {
    let fallback=fixture()
    fallback.port=port
    fallback.model.wireless.step = .starting
    fallback.link=USBLink(viewerPort:port,transport:nil,reverseName:"fixture",transportID:port==41004 ? 8:9)
    fallback.lanClient.emit?(.ended("fixture",recoverable:false))
    precondition(fallback.usbRequest != nil && fallback.attaching)
    if port==41006 {fallback.stopConnection()}
    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.10))
    precondition(!fallback.attaching && fallback.phase == .offline && fallback.link==nil)
    precondition(fallback.usbRequest==nil && !fallback.awaitingUSB)
    if port==41005 {precondition(fallback.model.message?.contains("其他电脑")==true)}
    if port==41006 {precondition(fallback.model.message==nil)}
}
print("PASS Wi-Fi failure will not recover another cable or invite a different computer, user stop cancels recovery")
func startHandoff(_ active:Bool=true)->Coordinator {
    let c=Coordinator()
    c.port=41100;c.worker=Process();c.phase = .ready
    c.currentClient = .touch;c.verifiedConnection=true
    c.link=USBLink(viewerPort:41101,transport:nil,reverseName:"fixture",transportID:9)
    c.usbTablet=USBTablet(name:"fixture",gestureEligible:active,panel:.xiaomi,rates:[60],code:300,busy:true,transportID:9)
    fixtureLeaseCompletion=nil
    fixtureLeaseActive=active
    c.connectWireless()
    precondition(c.model.wireless.step == .pairing && c.lanClient.calls==0)
    precondition((fixtureLeaseCompletion != nil)==active)
    return c
}
func settle(_ seconds:Double=0.08) {RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds))}
for mode in ["cancel","failed","wrongID","locked","silent","timeout","lateStop"] {
    let c=startHandoff()
    switch mode {
    case "cancel":c.cancelWireless()
    case "wrongID":c.link?.transportID=10
    case "locked":c.cancelUSBHandoffOnLock()
    case "silent":fixtureMedia=false
    case "timeout":settle(0.32)
    default:break
    }
    fixtureLeaseCompletion?(mode != "failed")
    if mode=="lateStop"{c.cancelWireless()}
    settle()
    precondition(c.model.wireless.step == .idle && c.phase == .ready && c.pairRequest==nil,mode)
    precondition(c.link?.viewerPort==41101 && c.lanClient.calls==0 && fixturePaired==0)
    precondition(c.wirelessUSBSource==nil && !c.attaching)
    fixtureMedia=true
}
let recovered=startHandoff()
fixtureLeaseCompletion?(true)
settle()
precondition(recovered.model.wireless.step == .authorizing && recovered.lanClient.calls==1 && fixturePaired==1)
recovered.lanClient.emit?(.requestingVideo)
recovered.lanClient.emit?(.ended("rejected",recoverable:false))
settle()
precondition(recovered.link?.viewerPort==41101 && recovered.phase == .ready && recovered.wirelessUSBSource==nil)
precondition(!recovered.attaching && recovered.usbRequest==nil && recovered.model.wireless.step == .idle)
let ordinary=startHandoff(false)
settle()
precondition(ordinary.pairRequest==nil && ordinary.lanClient.calls==1 && fixturePaired==2)
ordinary.cancelWireless()
precondition(ordinary.link?.viewerPort==41101 && ordinary.phase == .ready)
fixtureLeaseActive=false
print("PASS Xiaomi release before pairing, cancellation, timeout, lock, no frame, cable swap, existing USB reuse, ordinary tablet bypass")

precondition(lost.lanClient.calls==2)
lost.lanClient.emit?(.streaming)
lost.lanClient.emit?(.tabletLocked)
checkOffline(lost)
print("PASS Wi-Fi lock publishes offline immediately without error or retry, ignores late EOF, cancels pending USB handoff")
print("PASS Wi-Fi loss enters recovery and retries, lock after reconnect clears both timers")
let id=Data((1...16).map(UInt8.init))
let name="padside-resume-0102030405060708090a0b0c0d0e0f10"
func endpoint(_ name:String,_ type:String="_padside._tcp",_ domain:String="local.")->NWEndpoint {
    .service(name:name,type:type,domain:domain,interface:nil)
}
func flush(){RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))}
func asleep()->Coordinator {
    let c=fixture()
    c.lanClient.emit?(.lockedForResume(id))
    flush()
    checkOffline(c)
    precondition(c.model.wireless.waitingForUnlock && c.unlockWait != nil && c.unlockAttempt==nil)
    return c
}
precondition(WirelessUnlock(peer:peer,id:Data(repeating:0,count:16))==nil)
let wake=asleep(),observer=wake.unlockWait!
for e in [endpoint("padside-ordinary"),endpoint(name+"-2"),endpoint(name,"_http._tcp"),endpoint(name,"_padside._tcp","unrelated.")]{
    observer.sample(e)
    precondition(wake.lanClient.calls==1 && wake.unlockWait===observer)
}
observer.sample(endpoint(name));observer.sample(endpoint(name))
precondition(wake.lanClient.calls==2 && wake.lanClient.sentResume==id && !wake.model.wireless.waitingForUnlock)
wake.lanClient.emit?(.requestingVideo)
wake.lanClient.emit?(.streaming)
precondition(wake.model.wireless.step == .live && wake.unlockAttempt==nil && wake.unlockWait==nil)
wake.stopConnection()
flush()
observer.sample(endpoint(name))
precondition(wake.lanClient.calls==2 && wake.phase == .offline && wake.unlockWait==nil)
let manual=fixture()
manual.stopConnection()
manual.lanClient.emit?(.lockedForResume(id))
flush()
precondition(manual.unlockWait==nil && manual.phase == .offline && manual.lanClient.calls==1)
let early=fixture()
early.lanClient.emit?(.lockedForResume(id))
early.cancelUnlockWait()
flush()
precondition(early.unlockWait==nil && early.lanClient.calls==1)
let cancel=asleep(),old=cancel.unlockWait!
cancel.cancelWireless()
old.sample(endpoint(name))
precondition(cancel.lanClient.calls==1 && cancel.unlockAttempt==nil && !cancel.model.wireless.waitingForUnlock)
for sentVideo in [false,true] {
    let stopped=asleep(),ticket=stopped.unlockWait!
    ticket.sample(endpoint(name))
    precondition(stopped.lanClient.calls==2 && stopped.unlockAttempt != nil)
    if sentVideo {stopped.lanClient.emit?(.requestingVideo);stopped.stopConnection()}
    else {stopped.cancelWireless()}
    stopped.lanClient.emit?(.streaming)
    flush()
    ticket.sample(endpoint(name))
    precondition(stopped.lanClient.calls==2 && stopped.phase == .offline && stopped.unlockWait==nil &&
        stopped.unlockAttempt==nil && stopped.model.wireless.step == .idle && stopped.wifiRetry==nil)
}
print("PASS user-cancelled verification and in-flight stream ignore a late first frame and duplicate unlock")
let changed=asleep()
fixturePeer=nil
changed.unlockWait?.sample(endpoint(name))
fixturePeer=peer
precondition(changed.lanClient.calls==1 && changed.unlockWait==nil)
let air=asleep()
fixtureAirPlay=true
air.unlockWait?.sample(endpoint(name))
fixtureAirPlay=false
precondition(air.lanClient.calls==1 && air.unlockWait==nil)
let asleepMac=asleep()
fixtureConsole=false
asleepMac.unlockWait?.sample(endpoint(name))
fixtureConsole=true
precondition(asleepMac.lanClient.calls==1 && asleepMac.unlockWait==nil)
let refused=asleep()
refused.unlockWait?.sample(endpoint(name))
refused.lanClient.emit?(.requestingVideo)
refused.lanClient.emit?(.ended("stale",recoverable:true))
flush()
precondition(refused.lanClient.calls==2 && refused.phase == .offline && refused.unlockAttempt==nil && refused.wifiRetry==nil)
let second=asleep()
second.unlockWait?.sample(endpoint(name))
second.lanClient.emit?(.requestingVideo)
second.lanClient.emit?(.streaming)
let again=Data(repeating:77,count:16)
second.lanClient.emit?(.lockedForResume(again))
flush()
second.unlockWait?.sample(endpoint(name))
precondition(second.lanClient.calls==2)
second.unlockWait?.sample(endpoint(LANPolicy.resumeService(again)))
precondition(second.lanClient.calls==3 && second.lanClient.sentResume==again)
print("PASS exact unlock instance, single automatic request, two lock cycles, duplicate and stale record ignored")
print("PASS manual stop, cancel during teardown or wait, changed pairing, AirPlay, Mac lock and refusal never resume")
SWIFT
setopt extendedglob
swiftc -swift-version 5 "$out"/{main,LANClient,WirelessControl,WirelessUnlock,LANPeer,NativeTrial,PanelState}.swift src/Desktop/USBTablet.swift src/Flick/*.swift src/Audio/*.swift src/Wireless/*.swift~*/(LANClient|WirelessControl|WirelessUnlock|LANPeer).swift src/Keyboard/*.swift src/Native/*.swift~*/NativeTrial.swift src/{Instance,DisplayTone,StatusGlyph,QuickPanel,USBRelay,Receiver,UIScale,SizeComparison,PracticeWindow}.swift src/host/Sources/MacExtend/{TouchOptions,StreamStats,DisplaySizing}.swift -o "$out/fixture"
"$out/fixture"
