// Read-only acceptance check for the running Mac controller on this machine.
// Run from the project folder with: swift src/tests/CheckLive.swift
// No prompt, launch, settings change or injected events.
import AppKit
import ApplicationServices
import CoreGraphics

let expected=URL(fileURLWithPath:"/Applications/MorkSidePad.app",isDirectory:true).standardizedFileURL
let id="local.padside.xiaomi6pro"
func require(_ condition:Bool,_ description:String){
    guard condition else{print("FAIL",description);exit(1)}
    print("OK",description)
}
func read(_ element:AXUIElement,_ name:String)->CFTypeRef?{
    var v:CFTypeRef?
    guard AXUIElementCopyAttributeValue(element,name as CFString,&v) == .success else{return nil}
    return v
}
func children(_ item:AXUIElement)->[AXUIElement] {read(item,kAXChildrenAttribute) as? [AXUIElement] ?? []}
func rect(_ item:AXUIElement)->CGRect? {
    guard let pos=read(item,kAXPositionAttribute),let size=read(item,kAXSizeAttribute),
          CFGetTypeID(pos)==AXValueGetTypeID(),CFGetTypeID(size)==AXValueGetTypeID() else{return nil}
    var r=CGRect.zero
    guard AXValueGetValue(pos as! AXValue,.cgPoint,&r.origin),
          AXValueGetValue(size as! AXValue,.cgSize,&r.size) else{return nil}
    return r
}
let installed=Bundle(url:expected)
require(installed?.bundleIdentifier==id && installed?.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String=="MorkSidePad","installed name and identifier")
require(installed?.object(forInfoDictionaryKey:"LSMultipleInstancesProhibited") as? Bool==true,"Launch Services singleton flag")
let instances=NSRunningApplication.runningApplications(withBundleIdentifier:id).filter{!$0.isTerminated}
require(instances.count==1 && instances.first?.bundleURL?.standardizedFileURL.path==expected.path,"one active controller from /Applications")
let pid=instances[0].processIdentifier
let candidates=NSWorkspace.shared.urlsForApplications(withBundleIdentifier:id)
let urls=Set(candidates.filter{FileManager.default.fileExists(atPath:$0.path)}.map{$0.resolvingSymlinksInPath().standardizedFileURL.path})
let installedRoots=["/Applications/",FileManager.default.homeDirectoryForCurrentUser.path+"/Applications/"]
let installedPaths=urls.filter{path in installedRoots.contains(where:{path.hasPrefix($0)})}
print("Registered copies in Applications",installedPaths.count)
require(installedPaths==[expected.path],"one installed path")
let current=NSScreen.screens.compactMap{screen -> CGDirectDisplayID? in
    guard let i=(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
          CGDisplayVendorNumber(i)==0x4d45,CGDisplayModelNumber(i)==0x606,CGDisplaySerialNumber(i)==0x06060307 else{return nil}
    return i
}
require(current.count==1,"one tablet")
let screen=current[0]
require(CGDisplayIsActive(screen) != 0 && CGDisplayIsBuiltin(screen)==0 && CGDisplayIsMain(screen)==0 && CGDisplayIsInMirrorSet(screen)==0,"independent desktop")
guard let mode=CGDisplayCopyDisplayMode(screen) else{exit(1)}
print("Points",mode.width,mode.height,"backing",mode.pixelWidth,mode.pixelHeight,"Hz",mode.refreshRate)
if CommandLine.arguments.contains("--144") || CommandLine.arguments.contains("--profiles") {
    require(abs(mode.refreshRate-144)<0.75,"144 Hz desktop")
} else {require((29.5...144.75).contains(mode.refreshRate),"negotiated display mode")}
if CommandLine.arguments.contains("--match"){
    let builtIn=NSScreen.screens.compactMap{($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value}.first{CGDisplayIsBuiltin($0) != 0}
    guard let builtIn,let source=CGDisplayCopyDisplayMode(builtIn) else{exit(1)}
    let mm=CGDisplayScreenSize(builtIn)
    let target=mm.width/Double(source.width)
    let x=(25.4*2880/309.049)/Double(max(mode.width,mode.height))
    let y=(25.4*1800/308.918)/Double(min(mode.width,mode.height))
    print(String(format:"mm per point: Mac %.6f, tablet %.6f × %.6f",target,x,y))
    require(mode.pixelWidth==2*mode.width && mode.pixelHeight==2*mode.height,"matching desktop is HiDPI")
    require(max(abs(x/target-1),abs(y/target-1))<0.0011,"same physical size within point rounding")
}
if CommandLine.arguments.contains("--profiles") {
    let opts=[kCGDisplayShowDuplicateLowResolutionModes:true] as CFDictionary
    let modes=CGDisplayCopyAllDisplayModes(screen,opts) as? [CGDisplayMode] ?? []
    for (width,height,scale) in [(1184,740,2),(1440,900,2),(1920,1200,2),(2880,1800,1)]{
        require(modes.contains{other in
            max(other.width,other.height)==width && min(other.width,other.height)==height &&
            other.pixelWidth==other.width*scale && other.pixelHeight==other.height*scale &&
            abs(other.refreshRate-144)<0.75
        },"selectable \(width) × \(height) @\(scale)x 144 Hz")
    }
}
if CommandLine.arguments.contains("--150"){
    require(mode.width==1920 && mode.height==1200 && mode.pixelWidth==3840 && mode.pixelHeight==2400,"150% landscape HiDPI")
}
if #available(macOS 27.0,*) {
    for s in NSScreen.screens where (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==screen {
        print("NSScreen.touchCapabilities",s.touchCapabilities.rawValue)
    }
}
guard AXIsProcessTrusted() else{print("SKIP tray, Dock and windows. No accessibility access for this checker.");exit(0)}
let app=AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app,0.4)
let settings=(read(app,kAXWindowsAttribute) as? [AXUIElement] ?? []).filter{read($0,kAXTitleAttribute) as? String=="MorkSidePad"}
require(settings.count<=1,"at most one settings window")
guard let item=read(app,kAXExtrasMenuBarAttribute),CFGetTypeID(item)==AXUIElementGetTypeID() else{print("FAIL menu bar");exit(1)}
let menu=children(item as! AXUIElement)
require(menu.count==1,"one menu bar button")
if let r=rect(menu[0]) {
    var hit:AXUIElement?,owner:pid_t=0
    let status=AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(r.midX),Float(r.midY),&hit)
    guard let hit,status == .success,AXUIElementGetPid(hit,&owner) == .success else{print("menu item could not be hit tested");exit(1)}
    print("Menu bar button",r)
    if CommandLine.arguments.contains("--compact"){require(r.width<=22,"compact menu bar item")}
    // The menu bar follows the active display when the tablet gets a tap.
    // Check both real displays and require the hit to be the app's exact item.
    let owningScreen=NSScreen.screens.compactMap{v in
        (v.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }.first{CGDisplayIsActive($0) != 0 && CGDisplayBounds($0).contains(r)}
    print("Menu bar on",owningScreen==CGMainDisplayID() ? "primary":"secondary","owner matches",owner==pid,"bounds match",rect(hit)==r)
    require(owningScreen != nil && owner==pid && rect(hit)==r,"button visible at the reported point")
}else{exit(1)}
guard let dock=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first else{exit(1)}
let tiles=children(AXUIElementCreateApplication(dock.processIdentifier)).flatMap(children).filter {
    read($0,kAXSubroleAttribute) as? String=="AXApplicationDockItem" &&
    (read($0,kAXURLAttribute) as? URL)?.resolvingSymlinksInPath().standardizedFileURL.path==expected.path
}
require(tiles.count==1,"one Dock item")
