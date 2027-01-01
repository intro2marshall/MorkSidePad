#!/bin/zsh
# MorkSidePad · macOS 27+. One session only. Uses built-in osascript and
# system frameworks. No installation, input injection, sudo or launch agent.
set -eu
if (( $(/usr/bin/sw_vers -productVersion | /usr/bin/cut -d. -f1) < 27 )); then
  echo "需要 macOS 27 及以上版本。当前仍可使用 AirPlay 画面。"
  exit 1
fi
function padside_air_touch() {
/usr/bin/osascript -l JavaScript - "$1" <<'END_AIR_TOUCH'
ObjC.import("AppKit")
ObjC.import("CoreGraphics")
ObjC.import("IOKit")
const u="unsigned int"
ObjC.bindFunction("CFUUIDCreateString",["id",["void *","void *"]])
ObjC.bindFunction("CGDisplayCreateUUIDFromDisplayID",["void *",[u]])
ObjC.bindFunction("IOServiceMatching",["id",["char *"]])
ObjC.bindFunction("IOServiceGetMatchingServices",["int",[u,"id","unsigned int *"]])
ObjC.bindFunction("IOIteratorNext",[u,[u]])
ObjC.bindFunction("IOObjectRelease",["int",[u]])
ObjC.bindFunction("IORegistryEntryCreateCFProperty",["id",[u,"id","void *",u]])
ObjC.bindFunction("IORegistryEntrySearchCFProperty",["id",[u,"char *","id","void *",u]])
ObjC.bindFunction("IORegistryEntrySetCFProperty",["int",[u,"id","id"]])
ObjC.bindFunction("IORegistryEntryGetRegistryEntryID",["int",[u,"unsigned long long *"]])
// Public 5-finger report descriptor bundled in the tablet receiver.
const descriptor="BQ0JBKEBhSEVACUBdQGVBAkioQKkCUIJMglHCTSBAoEDCVElBXUIlQGBAgUBJv9/dRCVAgkwCTGBArTACSKhAqQJQgkyCUcJNIECgQMJUSUFdQiVAYECBQEm/391EJUCCTAJMYECtMAJIqECpAlCCTIJRwk0gQKBAwlRJQV1CJUBgQIFASb/f3UQlQIJMAkxgQK0wAkioQKkCUIJMglHCTSBAoEDCVElBXUIlQGBAgUBJv9/dRCVAgkwCTGBArTACSKhAqQJQgkyCUcJNIECgQMJUSUFdQiVAYECBQEm/391EJUCCTAJMYECtMAJVCUFdQiVAYECwA=="
function value(o){return o&&!o.isNil()?ObjC.unwrap(o):null}
function display(){
    const matches=ObjC.unwrap($.NSScreen.screens).filter(s=>{
        const n=Number(value(s.deviceDescription.objectForKey("NSScreenNumber")))
        return /^(?:padside - Pad 6 Pro|MorkSidePad - [A-Za-z0-9_-][A-Za-z0-9 _-]{0,27})(?: *[(（][^()（）]+[)）])?$/.test(value(s.localizedName))&&
            $.CGDisplayVendorNumber(n)===1633775724&&$.CGDisplayModelNumber(n)===1634300528
    })
    if(matches.length!==1)throw Error("请先通过 AirPlay 把 MorkSidePad 设为独立扩展屏。")
    const s=matches[0], id=Number(value(s.deviceDescription.objectForKey("NSScreenNumber")))
    if(!id||!$.CGDisplayIsActive(id)||$.CGDisplayIsMain(id)||$.CGDisplayIsInMirrorSet(id)||
       $.CGDisplayIsAsleep(id)||$.CGDisplayRotation(id)!==0)
        throw Error("屏幕须处于扩展、唤醒、横向状态，且不是主屏。")
    let m=$.CGDisplayCopyDisplayMode(id)
    const width=$.CGDisplayModeGetPixelWidth(m),height=$.CGDisplayModeGetPixelHeight(m)
    if(!(width>height&&width<=4096&&height>0))throw Error("请先确认显示模式。")
    const uuid=value($.CFUUIDCreateString(null,$.CGDisplayCreateUUIDFromDisplayID(id)))
    if(!uuid||!/^[A-F0-9-]{36}$/i.test(uuid))throw Error("找不到显示器标识。")
    return {id:id,uuid:uuid,width:width,height:height,touch:(Number(s.touchCapabilities)&1)!==0}
}
function scan(kind,visit){
    const iterator=Ref(), d=$.IOServiceMatching(kind)
    d.setObjectForKey($({PrimaryUsagePage:13,PrimaryUsage:4}),"IOPropertyMatch")
    if($.IOServiceGetMatchingServices(0,d,iterator)!==0)throw Error("读不到蓝牙设备状态。")
    try{
        let service
        while(service=$.IOIteratorNext(iterator[0])){
            try{
                const own=k=>$.IORegistryEntryCreateCFProperty(service,$(k),null,0)
                const from=k=>$.IORegistryEntrySearchCFProperty(service,"IOService",$(k),null,3)
                if(value(own("PrimaryUsagePage"))!==13||value(own("PrimaryUsage"))!==4||
                   value(from("Transport"))!=="Bluetooth")continue
                const data=from("ReportDescriptor")
                if(!data||data.isNil()||Number(data.length)!==247||
                   value(data.base64EncodedStringWithOptions(0))!==descriptor)continue
                const rid=Ref()
                if($.IORegistryEntryGetRegistryEntryID(service,rid)!==0||!rid[0])throw Error("无法核验触摸设备。")
                const props=own("HIDEventServiceProperties")
                const local=(props&&!props.isNil()?value(props.objectForKey("displayUUID")):null)||value(own("displayUUID"))
                const inherited=value(from("displayUUID"))
                visit(service,String(rid[0]),local,inherited)
            }finally{$.IOObjectRelease(service)}
        }
    }finally{$.IOObjectRelease(iterator[0])}
}
function run(argv){
    let mode=argv[0], target=display()
    const kinds=["IOHIDDevice","AppleUserHIDEventService","IOHIDEventService"]
    const ids=[null,null]
    let bound=false
    function visit(type,write){
        const ix=type===0?0:1
        scan(kinds[type],(service,rid,local,ancestor)=>{
            if(ids[ix]&&ids[ix]!==rid)throw Error("出现多个触摸屏，请断开后重试。")
            ids[ix]=rid
            for(const existing of [local,ancestor]){
                if(existing&&String(existing).toLowerCase()!==target.uuid.toLowerCase())
                    throw Error("已有其他屏幕占用，保留原关联。")
            }
            if(ix===1&&local)bound=true
            if(!write||local)return
            let current=display()
            if(current.id!==target.id||current.uuid!==target.uuid||
               current.width!==target.width||current.height!==target.height)throw Error("显示器已变更。")
            $.IORegistryEntrySetCFProperty(service,$("displayUUID"),$(target.uuid))
        })
    }
    for(let i=0;i<3;i++)visit(i,false)
    if(mode==="probe")return "已找到独立扩展屏。触摸设备 "+(ids[1]?"已连接":"未连接")+"，多点触控 "+(target.touch?"可用":"未就绪")
    if(mode==="check")return bound&&target.touch?"paired":"pending"
    if(mode!=="listen")throw Error("无效参数")
    if(ids[0]||ids[1]){
        if(bound&&target.touch)return
        throw Error("请先在平板断开蓝牙触控，再重新运行。保留 AirPlay 画面。")
    }
    console.log("请在平板轻点画面 → 蓝牙触控 → 系统直触，选择这台 Mac 并点连接。等待 60 秒。")
    const end=Date.now()+60000
    let began=0
    while(Date.now()<end){
        for(let i=0;i<3;i++)visit(i,true)
        if(bound)return
        if(ids[1]&&!began)began=Date.now()
        if(began&&Date.now()-began>1800)break
        $.NSThread.sleepForTimeInterval(.0015)
    }
    throw Error("未能关联。请断开平板蓝牙触控，重新运行命令后再连接。")
}
END_AIR_TOUCH
}
if [[ "${1:-}" == "--probe" ]]; then
  padside_air_touch probe
  exit
fi
padside_air_touch listen
for attempt in {1..14}; do
  if [[ "$(padside_air_touch check)" == "paired" ]]; then
    echo "已关联 MorkSidePad 扩展屏。请在平板确认启用直触，窗口现在可以关闭。"
    exit 0
  fi
  /bin/sleep 0.16
done
echo "未收到系统多点触控确认。请在平板断开触控，重新运行命令再连接。"
exit 1
