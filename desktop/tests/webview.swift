// Offline regression suite for the production web assets, isolated from devices,
// accounts, persistent WebKit data and the native controller.
import AppKit
import WebKit

final class Assets: NSObject, WKURLSchemeHandler {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("dist")
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        do {
            guard let url = task.request.url, url.host == "local",
                  url.path == "/index.html" || (url.path.hasPrefix("/assets/") && url.pathComponents.count == 3)
            else {throw URLError(.badURL)}
            let file = root.appendingPathComponent(url.path).standardizedFileURL
            guard file.path.hasPrefix(root.path + "/") else {throw URLError(.badURL)}
            let body = try Data(contentsOf:file)
            let type = ["html":"text/html", "js":"text/javascript", "css":"text/css"][file.pathExtension] ?? "application/octet-stream"
            task.didReceive(URLResponse(url:url, mimeType:type, expectedContentLength:body.count, textEncodingName:"utf-8"))
            task.didReceive(body)
            task.didFinish()
        } catch {task.didFailWithError(error)}
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

struct Failure: Error, CustomStringConvertible {
    var description: String
    init(_ text:String) {description = text}
}

@MainActor final class Suite {
    let view: WKWebView
    let window: NSPanel
    let destination: URL
    var checks = 0
    var renders = 0

    init() throws {
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("tests")
        destination = root.appendingPathComponent(".build")
        try FileManager.default.createDirectory(at:destination, withIntermediateDirectories:true)
        let fixture = try String(contentsOf:root.appendingPathComponent("bridge-fixture.js"), encoding:.utf8)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(Assets(),forURLScheme:"mork-ui")
        configuration.userContentController.addUserScript(WKUserScript(source:fixture, injectionTime:.atDocumentStart, forMainFrameOnly:true))
        let rect=NSRect(x:0,y:0,width:960,height:680)
        window = NSPanel(contentRect:rect, styleMask:[.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
        view = WKWebView(frame:rect,configuration:configuration)
        window.contentView = view
        window.setFrameOrigin(NSPoint(x:-12000,y:-12000))
        window.alphaValue=0.001
        window.orderBack(nil)
        theme(true)
    }
    func theme(_ dark:Bool) {
        let appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
        window.appearance = appearance
        view.appearance = appearance
    }
    func resize(_ width:Int,_ height:Int) {
        window.setContentSize(NSSize(width:width,height:height))
        view.frame=NSRect(x:0,y:0,width:width,height:height)
    }
    func pause(_ ms:UInt64=130) async throws {try await Task.sleep(nanoseconds:ms*1_000_000)}
    func load(_ quick:Bool=false) async throws {
        let url = URL(string:"mork-ui://local/index.html" + (quick ? "?panel=quick":""))!
        view.load(URLRequest(url:url))
        for _ in 0..<60 {
            try await pause(100)
            if let ready = try? await view.evaluateJavaScript("!!document.querySelector('main,.quick-panel')") as? Bool, ready {return}
        }
        let report = try? await view.evaluateJavaScript("[document.hidden, document.body.innerText, window.fixture?.errors, window.fixture?.snapshots]")
        throw Failure("UI did not start: \(String(describing:report))")
    }
    @discardableResult func js(_ script:String) async throws -> Any? {
        let result = try await view.evaluateJavaScript(script)
        try await pause()
        return result
    }
    func check(_ script:String) async throws {
        guard let value = try await view.evaluateJavaScript("Boolean(\(script))") as? Bool, value else {
            throw Failure("Assertion failed: \(script)")
        }
        checks += 1
    }
    func capture(_ name:String) async throws {
        try await pause(130)
        try await check("fixture.errors.length === 0")
        let leaks = try await view.evaluateJavaScript("fixture.overflow()") as? [String] ?? []
        if !leaks.isEmpty {throw Failure("\(name) horizontal overflow \(leaks)")}
        let options = WKSnapshotConfiguration()
        options.snapshotWidth = NSNumber(value:Double(view.bounds.width/window.backingScaleFactor))
        let image = try await view.takeSnapshot(configuration:options)
        guard let bitmap=image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)),
              let png=bitmap.representation(using:.png, properties:[:]) else {throw Failure("Snapshot failed")}
        try png.write(to:destination.appendingPathComponent(name+".png"))
        renders += 1
        print("Rendered \(name), \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
    }
    func run() async throws {
        try await load()
        try await capture("overview")
        try await js("fixture.page('显示')")
        try await capture("display")
        try await check("!document.body.innerText.includes('（原生）') && !document.querySelector('select[aria-label=输出分辨率]')")
        try await js("fixture.patch({hz:30,rates:[60,90,120,144],physical:'1920 × 1200'})")
        try await check("document.querySelector('select[aria-label=副屏刷新率]').value==='30' && document.body.innerText.includes('1920 × 1200')")
        try await capture("display-fallback")
        try await js("fixture.reset()")
        try await js("document.querySelector('.edge button').dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',bubbles:true})); void(0)")
        try await check("fixture.state.edge === '右'")
        try await js("fixture.click('左侧')")
        try await js("fixture.click('右侧')")
        try await check("fixture.state.edge === '右'")
        try await js("fixture.click('上方')")
        try await capture("vertical")
        try await js("fixture.click('左侧'); fixture.click('60 Hz')")
        try await check("fixture.state.hz===60 && fixture.state.edge === '左'")
        try await js("fixture.click('120 Hz'); fixture.click('触控优先')")
        try await check("fixture.state.scale === -2")
        try await js("fixture.page('触控')")
        try await capture("touch")
        try await js("fixture.patch({systemTouchSupported:false})")
        try await check("document.body.innerText.includes('需要 macOS 27') && !document.body.innerText.includes('开始验证')")
        try await capture("touch-legacy")
        try await js("fixture.patch({systemTouchSupported:true})")
        try await js("fixture.click('开始验证')")
        try await check("fixture.state.trialPhase === 'testing'")
        try await js("fixture.patch({trialPhase:'verified',canEnable:true})")
        try await js("fixture.click('本次启用')")
        try await check("fixture.state.systemInput")
        try await js("fixture.click('停用')")
        try await js("fixture.click('鼠标拖动')")
        try await check("fixture.state.mode === 'mouse'")
        try await js("fixture.click('关闭触控')")
        try await check("!document.querySelector('[aria-label=滚动速度]')")
        try await js("fixture.click('兼容触控')")
        try await js("fixture.page('平板手势')")
        try await capture("gestures")
        try await js("fixture.click('iPad 手势')")
        try await check("fixture.state.style === 'iPad' && document.body.innerText.includes('三指编辑手势')")
        try await js("fixture.page('四指移窗')")
        try await capture("flick")
        try await js("fixture.click('试滑检测')")
        try await js("fixture.page('声音')")
        try await check("fixture.state.flickTesting===false")
        try await capture("audio")
        try await js("fixture.click('声音跟随屏幕焦点')")
        try await check("fixture.state.soundEnabled===false")
        try await js("fixture.page('连接')")
        try await capture("connection")
        try await js("fixture.patch({wifiStep:'authorizing',busy:true})")
        try await check("document.body.innerText.includes('MorkSidePad Wi-Fi')")
        try await js("fixture.page('设备总览')")
        try await capture("wireless-verification")
        try await check("document.body.innerText.includes('MorkSidePad Wi-Fi')")
        try await js("fixture.click('取消连接')")
        try await check("fixture.actions.at(-1)[0]==='cancelWifi' && fixture.state.phase==='ready' && !fixture.state.busy")
        try await js("fixture.page('连接')")
        try await check("document.body.innerText.includes('110.1 fps') && document.body.innerText.includes('118.7 fps') && document.body.innerText.includes('113.9 fps') && document.body.innerText.includes('115.2 fps')")
        try await js("fixture.patch({touchMs: 240})")
        try await check("document.body.innerText.includes('接触不足 250 毫秒') && !document.body.innerText.includes('110.1 fps')")
        try await js("fixture.patch({touchMs: 1930})")
        try await check("document.body.innerText.includes('离屏不足 250 毫秒') && !document.body.innerText.includes('118.7 fps')")
        try await js("fixture.patch({touchMs: 1130})")
        try await js("fixture.click('移除配对…')")
        try await check("!!document.querySelector('dialog[open]') && fixture.state.paired")
        try await js("fixture.click('取消')")
        try await check("fixture.state.paired && !document.querySelector('dialog[open]')")
        try await js("fixture.showHeading('Mac 发送')")
        try await capture("stats")
        try await js("fixture.patch({sampleMs:null, touchMs:null, presentedFps:null, touchFps:null, coastFps:null, presentedDrops:null})")
        try await check("document.body.innerText.includes('暂无平板渲染数据') && !document.body.innerText.includes('未确认呈现')")
        try await capture("stats-missing")
        try await js("fixture.patch({nextInput:false, nextRecording:false});fixture.showHeading('Mac 权限')")
        try await check("document.body.innerText.includes('移窗和识别输入框还需') && document.body.innerText.includes('局域网无线投屏需要录屏权限')")
        try await capture("permission-detail")
        try await js("fixture.reset()")
        try await js("fixture.patch({phase:'offline',systemInput:false}); fixture.page('平板手势')")
        try await check("document.querySelector('[aria-label*=暂停小米]').disabled")
        try await js("fixture.patch({phase:'offline', paired:false});fixture.page('设备总览')")
        try await capture("offline")
        try await js("fixture.patch({phase:'connecting',busy:true,awaitingUSB:true})")
        try await check("document.body.innerText.includes('等待平板确认') && document.body.innerText.includes('核对数据线')")
        try await capture("usb-waiting")
        try await js("fixture.click('取消连接')")
        try await check("fixture.actions.at(-1)[0]==='stop' && !fixture.state.awaitingUSB && fixture.state.phase==='offline'")
        try await js("fixture.patch({phase:'connecting',busy:true,awaitingUSB:true});fixture.page('连接')")
        try await check("!document.body.innerText.includes('开始无线配对')")
        try await js("fixture.click('取消连接')")
        try await check("fixture.actions.at(-1)[0]==='stop' && !fixture.state.busy")
        try await js("fixture.patch({phase:'ready',wireless:true,wifiStep:'returning',busy:true})")
        try await capture("usb-returning")
        try await js("fixture.click('取消并断开')")
        try await check("fixture.actions.at(-1)[0]==='stop' && fixture.state.phase==='offline'")
        try await js("fixture.page('设备总览')")
        try await js("fixture.patch({nextRecording:false,nextInput:false})")
        try await capture("permissions")
        try await check("document.body.innerText.includes('检查录屏和辅助功能权限')")
        try await js("fixture.patch({nextRecording:true,nextInput:true})")
        try await js("fixture.click('无线配对')")
        try await capture("pairing")
        try await js("document.querySelector('.manual summary').click();document.querySelector('form').requestSubmit()")
        try await check("!!document.querySelector('[aria-invalid=true]') && fixture.state.pairStep==='searching'")
        try await js("fixture.click('选择')")
        try await capture("compare")
        try await js("fixture.click('一致，确认配对')")
        try await check("fixture.state.pairStep==='waiting'")
        try await js("fixture.click('取消配对')")
        try await js("fixture.patch({airSummary:'AirPlay 扩展显示器',airLabel:'触控已就绪',airDetail:'可直接点按或滑动。'})")
        try await capture("airplay")
        try await check("!document.body.innerText.includes('USB 已连接') && document.body.innerText.includes('Mac 无需安装客户端')")
        try await js("fixture.page('声音')")
        try await check("document.body.innerText.includes('由 macOS 管理') && !document.body.innerText.includes('声音留在 Mac')")
        try await js("fixture.reset();fixture.page('设备总览')")
        try await js("fixture.click('切换到无线')")
        try await check("document.body.innerText.includes('Wi-Fi 已连接')")
        try await capture("wifi")
        try await js("fixture.page('触控')")
        try await check("document.body.innerText.includes('局域网无线不支持蓝牙系统直触') && !document.body.innerText.includes('开始验证')")
        try await capture("wifi-touch")
        try await js("fixture.patch({systemInput:true})")
        try await check("document.body.innerText.includes('点按与滚动') && document.body.innerText.includes('兼容触控')")
        try await js("fixture.patch({systemInput:false})")
        try await js("fixture.patch({wifiStep:'retrying'})")
        try await check("document.body.innerText.includes('正在重连')")
        try await js("fixture.patch({wifiStep:'live',mirrored:true});fixture.page('显示')")
        try await check("!document.querySelector('.segments.edge')")
        try await capture("mirrored")
        try await js("fixture.page('连接')")
        try await check("document.body.innerText.includes('主屏桌面空间') && !document.body.innerText.includes('副屏刷新率') && !document.body.innerText.includes('输出分辨率')")
        try await js("fixture.reset();fixture.callback({payload:'audio'})")
        try await check("document.querySelector('h1').textContent==='声音'")
        try await js("window.dispatchEvent(new KeyboardEvent('keydown',{key:'1',metaKey:true}));void(0)")
        try await check("document.querySelector('h1').textContent==='设备总览'")
        try await js("fixture.hidden=true;document.dispatchEvent(new Event('visibilitychange'));fixture.previous=fixture.snapshots")
        try await pause(1500)
        try await check("fixture.snapshots===fixture.previous")
        try await js("fixture.hidden=false;document.dispatchEvent(new Event('visibilitychange'));void(0)")
        try await check("fixture.snapshots>fixture.previous")
        theme(false)
        try await capture("light")
        resize(820,580)
        for (i,label) in ["设备总览","显示","触控","平板手势","四指移窗","声音","连接"].enumerated() {
            try await js("fixture.page('\(label)')")
            try await capture("compact-\(i)")
        }
        try await js("fixture.click('收起侧栏')")
        try await capture("folded")
        try await js("fixture.unavailable=true;fixture.patch({})")
        try await check("!!document.querySelector('.startup')")
        try await js("fixture.unavailable=false;fixture.click('重新连接')")
        try await check("!!document.querySelector('main')")
        resize(344,336)
        theme(true)
        try await load(true)
        try await capture("quick")
        try await check("fixture.actions.some(([a,v])=>a==='quickHeight'&&v==='336')")
        try await js("fixture.patch({phase:'connecting',busy:true,awaitingUSB:true})")
        try await capture("quick-usb-waiting")
        try await js("fixture.click('取消连接')")
        try await check("fixture.actions.at(-1)[0]==='stop' && !fixture.state.awaitingUSB")
        try await js("fixture.patch({phase:'ready',wireless:true,wifiStep:'returning',busy:true})")
        try await js("fixture.click('取消并断开')")
        try await check("fixture.actions.at(-1)[0]==='stop' && !fixture.state.busy")
        try await js("fixture.patch({phase:'ready'})")
        try await js("fixture.click('更多控制')")
        resize(344,514)
        try await capture("expanded")
        try await check("document.body.innerText.includes('Mac 发送 115.2 fps')")
        try await js("const edge=document.querySelector('.quick-position select');edge.value='右';edge.dispatchEvent(new Event('change',{bubbles:true}));void(0)")
        try await check("fixture.actions.some(([a,v])=>a==='edge'&&v==='右')")
        try await check("fixture.actions.some(([a,v])=>a==='quickHeight'&&v==='514')")
        try await js("fixture.click('设备总览')")
        try await check("fixture.actions.some(([a,v])=>a==='navigate'&&v==='overview')")
        try await js("fixture.patch({phase:'offline',paired:false})")
        try await check("document.querySelector('.quick-device .toggle').getAttribute('aria-checked')==='false'")
        try await check("getComputedStyle(document.querySelector('.quick-device .toggle span')).transform==='none'")
        try await capture("quick-offline")
        try await js("fixture.click('更多选项')")
        try await check("!!document.querySelector('.menu-sheet')")
        try await capture("quick-menu")
        try await js("document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}));void(0)")
        try await check("!document.querySelector('.menu-sheet') && !fixture.actions.some(([a])=>a==='hideQuick')")
        print("Passed \(checks) page and interaction checks, \(renders) rendered states")
    }
}

let app=NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    do {
        let suite=try Suite()
        try await suite.run()
        app.terminate(nil)
    } catch {
        print("FAIL: \(error)")
        exit(1)
    }
}
app.run()
