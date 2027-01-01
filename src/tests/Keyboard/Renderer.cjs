// Optional test-only renderer. No remote content or user profile.
const {app,BrowserWindow,session,screen,Menu}=require('electron');
const fs=require('node:fs');
const dir=process.argv.at(-2);
fs.mkdirSync(dir,{recursive:true,mode:0o700});
app.setPath('userData',dir);
app.setPath('sessionData',dir);
app.setName("padside 输入控件测试");
const {createInterface}=require("node:readline")
let win;
const send=(x)=>console.log('TEST '+JSON.stringify(x))
app.whenReady().then(async()=>{
  Menu.setApplicationMenu(null)
  const display=screen.getAllDisplays().find(d=>d.id===Number(process.argv.at(-1)) && d.id!==screen.getPrimaryDisplay().id)
  if(!display)throw Error("missing display")
  const form=fs.readFileSync(__dirname+'/fields.html','utf8')
  const data="data:text/html;charset=UTF-8,"+encodeURIComponent(form)
  const isolated=session.fromPartition("isolated")
  isolated.setPermissionRequestHandler((web,permission,cb)=>cb(false))
  isolated.setPermissionCheckHandler(()=>false)
  isolated.webRequest.onBeforeRequest((r,cb)=>cb({cancel:!r.url.startsWith("data:")}))
  win=new BrowserWindow({...display.bounds,title:"padside 输入控件测试",frame:false,show:false,skipTaskbar:true,webPreferences:{session:isolated,sandbox:true,nodeIntegration:false,contextIsolation:true,devTools:false}})
  const w=win.webContents
  w.setWindowOpenHandler(()=>({action:"deny"}))
  w.on("will-navigate",ev=>ev.preventDefault())
  await w.loadURL(data)
  win.show()
  win.focus()
  const message=createInterface({input:process.stdin})
  message.on("close",()=>app.quit())
  message.on("line",async cmd=>{
    if(cmd==="end")return app.quit()
    if(cmd==="positions"){
      const rect=win.getContentBounds()
      const same=screen.getDisplayMatching(rect).id===display.id
      const coords=await w.executeJavaScript('["find","note","chat","reader","protected"].map(id=>{const b=document.getElementById(id).getBoundingClientRect();return [b.x+b.width/2,b.y+b.height/2]})')
      const p=coords.map(([x,y])=>[Math.round((rect.x+x-display.bounds.x)*2880/display.bounds.width),Math.round((rect.y+y-display.bounds.y)*1800/display.bounds.height)])
      return send([same,win.isFocused(),p])
    }
    if(cmd==="clear")await w.executeJavaScript('document.querySelector("#clear").click()')
    const status=await w.executeJavaScript('[document.hasFocus(),document.activeElement.id,verify(),edits]')
    send([win.isFocused(),...status])
  })
  send(["ready",process.pid])
  setTimeout(()=>app.quit(),55000)
}).catch(()=>{send(["setup error"]);app.quit()})
