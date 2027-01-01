#if WORKBENCH
import AppKit
import WebKit

/// Only compiled in the isolated preview. Drive the built Tauri views through
/// the same controls and commands as the installed app; never attach to a user
/// browser, read an existing session, or request system permissions.
@MainActor enum Workbench {
    enum Fault:Error {case view,content,ipc,layout}
    static func web(_ view:NSView?)->WKWebView? {
        if let w=view as? WKWebView{return w}
        return view?.subviews.compactMap{web($0)}.first
    }
    static func exercise(_ path:String) async throws {
        let output=URL(fileURLWithPath:path,isDirectory:true)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        func delay(_ ms:UInt64) async throws {try await Task.sleep(nanoseconds:ms*1_000_000)}
        try await delay(1500)
        let views=NSApp.windows.compactMap{web($0.contentView)}
        print("Tauri webviews",views.count)
        guard let page=views.first(where:{$0.bounds.width>500}),
              let quick=views.first(where:{$0.bounds.width<500}) else{throw Fault.view}
        func capture(_ browser:WKWebView,_ name:String) async throws {
            try await delay(280)
            let image=try await browser.takeSnapshot(configuration:nil)
            guard let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),
                  let data=bitmap.representation(using:.png,properties:[:]) else{throw Fault.view}
            try data.write(to:output.appendingPathComponent(name+".png"))
            let details=try await browser.evaluateJavaScript("""
                [innerWidth,innerHeight,document.body.scrollWidth,
                 document.querySelector('h1')?.innerText ?? 'quick',
                 document.querySelectorAll('button').length].join(' ')
                """)
            print("View",name,details ?? "unavailable")
        }
        try await capture(page,"overview")
        let count=try await page.evaluateJavaScript("document.querySelectorAll('nav button').length")
        guard count as? Int==7 else{throw Fault.content}
        let ok=try await page.callAsyncJavaScript("""
            const ipc=window.__TAURI_INTERNALS__
            const a=await ipc.invoke('snapshot')
            if (a.phase!=='offline' || !Array.isArray(a.choices)) return false
            const b=await ipc.invoke('perform',{action:'brightness',value:'62'})
            const c=await ipc.invoke('perform',{action:'resetTone',value:''})
            try { await ipc.invoke('perform',{action:'hz',value:'165'});return false } catch {}
            return b.brightness===62 && c.brightness===100
            """,arguments:[:],in:nil,contentWorld:.page)
        guard ok as? Bool==true else{throw Fault.ipc}
        for (index,name) in ["display","touch","gestures","flick","audio","connection"].enumerated() {
            _=try await page.evaluateJavaScript("document.querySelectorAll('nav button')[\(index+1)].click(); true")
            try await capture(page,name)
        }
        coordinator.showQuick()
        try await capture(quick,"quick-initial")
        _=try await quick.evaluateJavaScript("document.querySelector('.quick-panel button.text-btn[aria-expanded]').click(); true")
        try await capture(quick,"quick-changed")
        let expanded=try await quick.evaluateJavaScript("!!document.querySelector('.quick-panel.expanded')") as? Bool
        guard quick.bounds.height==(expanded==true ? 514:336) else{throw Fault.layout}
        _=try await quick.callAsyncJavaScript("""
            await window.__TAURI_INTERNALS__.invoke('perform',{action:'navigate',value:'overview'})
            return true
            """,arguments:[:],in:nil,contentWorld:.page)
        try await delay(300)
        let title=try await page.evaluateJavaScript("document.querySelector('h1').innerText")
        guard title as? String=="设备总览" else{throw Fault.content}
        page.window?.performClose(nil)
        try await delay(300)
        guard page.window?.isVisible==false else{throw Fault.view}
        coordinator.showControls()
        try await delay(300)
        guard page.window?.isVisible==true else{throw Fault.view}
        print("PASS native Tauri IPC, seven pages, quick panel resizing, navigation, close and reopen")
    }
}
#endif
