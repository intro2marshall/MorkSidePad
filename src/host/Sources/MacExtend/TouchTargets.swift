import AppKit
import ApplicationServices
import Foundation

/// Consult only the control role, its bounds and menu commands. No key capture,
/// text values or system-level gesture events. Document actions require a
/// matching front window so they cannot operate on a window on the other screen.
enum TouchTargets {
    private static func attr(_ e:AXUIElement,_ key:String)->CFTypeRef? {
        var v:CFTypeRef?
        guard AXUIElementCopyAttributeValue(e,key as CFString,&v) == .success else {return nil}
        return v
    }
    private static func obj(_ v:CFTypeRef?)->AXUIElement?{
        guard let v,CFGetTypeID(v)==AXUIElementGetTypeID() else{return nil}
        return (v as! AXUIElement)
    }
    private static func children(_ e:AXUIElement)->[AXUIElement]{
        attr(e,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    private static func frame(_ el:AXUIElement)->CGRect?{
        guard let pos=attr(el,kAXPositionAttribute),let sz=attr(el,kAXSizeAttribute),
              CFGetTypeID(pos)==AXValueGetTypeID(),CFGetTypeID(sz)==AXValueGetTypeID() else{return nil}
        var p=CGPoint.zero,s=CGSize.zero
        guard AXValueGetValue(pos as! AXValue,.cgPoint,&p),AXValueGetValue(sz as! AXValue,.cgSize,&s) else{return nil}
        return CGRect(origin:p,size:s)
    }
    private static func hit(_ p:CGPoint)->AXUIElement? {
        let sys=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys,0.065)
        var e:AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys,Float(p.x),Float(p.y),&e) == .success,let e else{return nil}
        AXUIElementSetMessagingTimeout(e,0.055)
        return e
    }
    static func isDraggable(_ p:CGPoint)->Bool {
        guard AXIsProcessTrusted(),let e=hit(p) else{return false}
        let role=attr(e,kAXRoleAttribute) as? String ?? ""
        switch role {
        case "AXSlider","AXSplitter","AXScrollBar","AXHandle","AXGrowArea","AXDockItem","AXRuler","AXColorWell","AXTitleBar":return true
        case "AXTextField","AXSecureTextField","AXButton","AXLink","AXMenuItem","AXWebArea":return false
        default:break
        }
        guard let window=obj(attr(e,kAXWindowAttribute)),let rect=frame(window),rect.contains(p) else{return false}
        let nearEdge = p.x-rect.minX<5 || rect.maxX-p.x<5 || rect.maxY-p.y<5
        let title = p.y-rect.minY<33 && rect.width>125 && rect.height>80
        return nearEdge || title
    }

    struct WindowButtons {
        let origin:CGPoint
        let window:AXUIElement
        let buttons:[AXUIElement?]
        let fullScreen:Bool
        let tiles:[AXUIElement?]
    }
    /// Only inspect the title area of a visible standard window. The first
    /// touch on its traffic lights opens our target-sized controls, never a
    /// window command. No window title, document contents or edit value is read.
    static func controls(at p:CGPoint,area:CGRect)->WindowButtons?{
        guard AXIsProcessTrusted(),area.contains(p) else{return nil}
        let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        let possible=list.contains{ row in
            guard (row[kCGWindowLayer as String] as? Int)==0,
                  (row[kCGWindowOwnerPID as String] as? Int32) != getpid(),
                  let dict=row[kCGWindowBounds as String] as? [String:Any],
                  let r=CGRect(dictionaryRepresentation:dict as CFDictionary),
                  r.contains(p) else{return false}
            return p.x-r.minX<102 && p.y-r.minY<62
        }
        guard possible,let target=hit(p) else{return nil}
        var pid:pid_t=0
        guard AXUIElementGetPid(target,&pid) == .success,pid>1,pid != getpid() else{return nil}
        let role=attr(target,kAXRoleAttribute) as? String ?? ""
        guard let window=role=="AXWindow" ? target:obj(attr(target,kAXWindowAttribute)),
              attr(window,kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              let box=frame(window),box.contains(p),
              p.x-box.minX<102,p.y-box.minY<62 else{return nil}
        let full=obj(attr(window,kAXFullScreenButtonAttribute))
        let controls=[obj(attr(window,kAXCloseButtonAttribute)),obj(attr(window,kAXMinimizeButtonAttribute)),
                      full ?? obj(attr(window,kAXZoomButtonAttribute))]
        var found=false
        let buttons:[AXUIElement?]=controls.map{ btn in
            guard let btn,let r=frame(btn),r.width>4,r.width<35,r.height>4,r.height<35,
                  area.contains(r),r.midX-box.minX<106,r.midY-box.minY<67 else{return nil}
            if r.insetBy(dx:-5,dy:-5).contains(p) {found=true}
            return (attr(btn,kAXEnabledAttribute) as? Bool)==true ? btn:nil
        }
        guard found,buttons.contains(where:{$0 != nil}) else{return nil}
        return WindowButtons(origin:p,window:window,buttons:buttons,fullScreen:full != nil,tiles:tileCommands(window,area:area))
    }
    static func perform(_ group:WindowButtons,at index:Int,in area:CGRect)->Bool{
        if index==3 || index==4 {return tile(group,side:index-3,area:area)}
        guard group.buttons.indices.contains(index),let button=group.buttons[index],
              let r=frame(button),area.contains(r),
              hypot(r.midX-group.origin.x,r.midY-group.origin.y)<98,
              let hit=hit(CGPoint(x:r.midX,y:r.midY)),CFEqual(hit,button),
              let owner=obj(attr(button,kAXWindowAttribute)),CFEqual(owner,group.window),
              (attr(button,kAXEnabledAttribute) as? Bool)==true else{return false}
        return AXUIElementPerformAction(button,kAXPressAction as CFString) == .success
    }

    private static func frontAt(_ p:CGPoint)->AXUIElement? {
        guard AXIsProcessTrusted(),let e=hit(p) else{return nil}
        var pid:pid_t=0
        guard AXUIElementGetPid(e,&pid) == .success,
              pid>1,pid==NSWorkspace.shared.frontmostApplication?.processIdentifier else{return nil}
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.090)
        guard let w=attr(e,kAXRoleAttribute) as? String=="AXWindow" ? e:obj(attr(e,kAXWindowAttribute)),
              let focus=obj(attr(app,kAXFocusedWindowAttribute)),CFEqual(w,focus),
              let bounds=frame(w),bounds.contains(p) else{return nil}
        return app
    }
    // Never type a global shortcut for an edit. Select only a standard command in
    // the focused app's Edit menu and revalidate the very same window on the Pad.
    static func edit(_ command:TabletAction,at p:CGPoint,button:Bool,area:CGRect)->UInt8 {
        guard AXIsProcessTrusted(),let front=NSWorkspace.shared.frontmostApplication else{return 2}
        let app=AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app,0.07)
        func target()->AXUIElement? {
            guard front.isActive,let w=obj(attr(app,kAXFocusedWindowAttribute)),let rect=frame(w),
                  area.contains(CGPoint(x:rect.midX,y:rect.midY)),
                  button || (rect.contains(p) && frontAt(p).map{CFEqual($0,app)}==true) else{return nil}
            if let field=obj(attr(app,kAXFocusedUIElementAttribute)),
               (attr(field,kAXSubroleAttribute) as? String=="AXSecureTextField" ||
                attr(field,"AXProtectedContent") as? Bool==true) {return nil}
            return w
        }
        guard let window=target() else{return 2}
        guard let bar=obj(attr(app,kAXMenuBarAttribute)),
              let edit=children(bar).first(where:{["编辑","編輯","Edit"].contains(attr($0,kAXTitleAttribute) as? String ?? "")})
        else{return 3}
        let key:String
        switch command {
        case .undo,.redo:key="Z"
        case .copy:key="C"
        case .paste:key="V"
        default:return 3
        }
        for list in children(edit) where attr(list,kAXRoleAttribute) as? String=="AXMenu" {
            for item in children(list) {
                guard (attr(item,kAXMenuItemCmdCharAttribute) as? String)?.uppercased()==key,
                      let mods=attr(item,kAXMenuItemCmdModifiersAttribute) as? Int,
                      mods==(command == .redo ? 1:0),
                      attr(item,kAXRoleAttribute) as? String=="AXMenuItem",
                      attr(item,kAXEnabledAttribute) as? Bool==true else{continue}
                guard let current=target(),CFEqual(window,current),unlocked else{return 2}
                return AXUIElementPerformAction(item,kAXPressAction as CFString) == .success ? 1:3
            }
        }
        return 3
    }
    enum CommandResult {case performed, notFocused, unavailable}
    static func document(_ p:CGPoint,zoom:Int=0,rotate:Int=0)->CommandResult{
        guard let a=frontAt(p) else{return .notFocused}
        guard let bar=obj(attr(a,kAXMenuBarAttribute)) else{return .unavailable}
        let sections:Set<String>=["视图","显示","查看","显示方式","View","檢視","顯示","窗口显示","工具","Tools"]
        let enlarge:Set<String>=["放大","放大显示","放大页面","放大网页","Zoom In","Zoom in","放大網頁"]
        let reduce:Set<String>=["缩小","缩小显示","缩小页面","缩小网页","Zoom Out","Zoom out","縮小","縮小網頁"]
        let cw:Set<String>=["向右旋转","顺时针旋转","Rotate Right","Rotate Clockwise","向右旋轉"]
        let ccw:Set<String>=["向左旋转","逆时针旋转","Rotate Left","Rotate Counterclockwise","向左旋轉"]
        let accepted = zoom != 0 ? (zoom>0 ? enlarge:reduce) : (rotate>0 ? cw:ccw)
        for m in children(bar) where sections.contains(attr(m,kAXTitleAttribute) as? String ?? "") {
            for list in children(m) {
                for item in children(list) {
                    guard accepted.contains(attr(item,kAXTitleAttribute) as? String ?? ""),
                          (attr(item,kAXEnabledAttribute) as? Bool)==true,
                          let confirmed=frontAt(p),CFEqual(confirmed,a) else{continue}
                    return AXUIElementPerformAction(item,kAXPressAction as CFString) == .success ? .performed:.unavailable
                }
            }
        }
        return .unavailable
    }

    /// Keep tiling inside the OS Window submenu. This retains macOS window
    /// management, app-specific minimum sizes and the normal restore command.
    private static func tileCommands(_ source:AXUIElement,area:CGRect)->[AXUIElement?] {
        var pid:pid_t=0
        guard AXUIElementGetPid(source,&pid) == .success,pid>1,
              NSWorkspace.shared.frontmostApplication?.processIdentifier==pid,
              let rect=frame(source),area.contains(CGPoint(x:rect.midX,y:rect.midY)),
              (attr(source,"AXFullScreen") as? Bool) != true else{return []}
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.06)
        guard let focus=obj(attr(app,kAXFocusedWindowAttribute)),CFEqual(source,focus),
              let bar=obj(attr(app,kAXMenuBarAttribute)) else{return []}
        let windows:Set<String>=["窗口","视窗","視窗","Window"]
        let moves:Set<String>=["移动与调整大小","移动和调整大小","移動與調整大小","移動與調整大小⋯","Move & Resize","Move and Resize"]
        let halves:[Set<String>]=[["左侧","左側","Left"],["右侧","右側","Right"]]
        func title(_ e:AXUIElement)->String {attr(e,kAXTitleAttribute) as? String ?? ""}
        func items(_ parent:AXUIElement)->[AXUIElement] {
            children(parent).filter{(attr($0,kAXRoleAttribute) as? String)=="AXMenu"}.flatMap(children)
        }
        guard let windowMenu=children(bar).first(where:{windows.contains(title($0))}),
              let submenu=items(windowMenu).first(where:{moves.contains(title($0))}),
              attr(submenu,kAXEnabledAttribute) as? Bool == true else{return []}
        var actions:[AXUIElement?]=[nil,nil]
        for entry in items(submenu) {
            guard let which=halves.firstIndex(where:{$0.contains(title(entry))}),
                  attr(entry,kAXRoleAttribute) as? String=="AXMenuItem",
                  attr(entry,kAXEnabledAttribute) as? Bool==true else{continue}
            actions[which]=entry
        }
        return actions.contains(where:{$0 != nil}) ? actions:[]
    }
    private static func tile(_ group:WindowButtons,side:Int,area:CGRect)->Bool {
        guard group.tiles.indices.contains(side),let original=group.tiles[side],
              let rect=frame(group.window),rect.contains(group.origin),
              let app=frontAt(group.origin),
              let focus=obj(attr(app,kAXFocusedWindowAttribute)),CFEqual(focus,group.window) else{return false}
        let current=tileCommands(group.window,area:area)
        guard current.indices.contains(side),let command=current[side],CFEqual(command,original),
              let last=frontAt(group.origin),CFEqual(last,app),
              let same=obj(attr(last,kAXFocusedWindowAttribute)),CFEqual(same,group.window) else{return false}
        return AXUIElementPerformAction(command,kAXPressAction as CFString) == .success
    }

    /// App Exposé is exposed by each running application's Dock item. Use
    /// that action only if present and unique; never type a global shortcut.
    static func exposeTarget(at p:CGPoint)->AXUIElement? {
        guard let focus=frontAt(p),let target=NSWorkspace.shared.frontmostApplication,
              let url=target.bundleURL?.standardizedFileURL,
              let dock=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first,
              dock.bundleURL?.standardizedFileURL.path=="/System/Library/CoreServices/Dock.app" else{return nil}
        var pid:pid_t=0
        guard AXUIElementGetPid(focus,&pid) == .success,pid==target.processIdentifier else{return nil}
        let app=AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app,0.075)
        var found:AXUIElement?
        for list in children(app) where attr(list,kAXRoleAttribute) as? String=="AXList" {
            for icon in children(list) {
                guard attr(icon,kAXSubroleAttribute) as? String=="AXApplicationDockItem",
                      let iconURL=attr(icon,kAXURLAttribute) as? URL,iconURL.standardizedFileURL.path==url.path else{continue}
                var names:CFArray?
                guard found==nil,AXUIElementCopyActionNames(icon,&names) == .success,
                      (names as? [String])?.contains("AXShowExpose")==true else{return nil}
                found=icon
            }
        }
        guard let confirmed=frontAt(p),CFEqual(confirmed,focus) else{return nil}
        return found
    }
    static func overview(_ p:CGPoint,direction:Int){
        if direction==2,let icon=exposeTarget(at:p) {
            _=AXUIElementPerformAction(icon,"AXShowExpose" as CFString)
            return
        }
        guard direction==1 else{return}
        DispatchQueue.main.async{
            let url=URL(fileURLWithPath:"/System/Applications/Mission Control.app")
            if FileManager.default.fileExists(atPath:url.path) {NSWorkspace.shared.open(url)}
        }
    }
}
