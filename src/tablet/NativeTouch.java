package local.padside.touch;

import android.Manifest;
import android.app.AlertDialog;
import android.bluetooth.*;
import android.content.pm.PackageManager;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.os.SystemClock;
import android.view.MotionEvent;
import android.widget.Toast;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Locale;
import android.content.SharedPreferences;
import android.util.Base64;

// The Mac controls the lifetime over the existing, authorised USB connection.
// Bluetooth transports only contacts from this activity. Pairing stays in
// system Settings. No scans, names in logs, global input or background service.
final class NativeTouch {
    static final int PERMISSION=2204;
    static final int WAIT=0, TEST=1, LIVE=2, END=3, HOLD=4;
    static final int PREPARING=0, PICK=1, CONNECTING=2, READY=3,
        DENIED=4, BLUETOOTH_OFF=5, NO_PEER=6, UNAVAILABLE=7, LOST=8, STOPPED=9, STALE=10;
    private final DisplayActivity screen;
    private final ContactFrame frame=new ContactFrame();
    private final MenuAim aim=new MenuAim();
    private TouchTuning tuning,gesture;
    private ReportPump sender;
    private boolean processingMove;
    private final int[] ids=new int[ContactFrame.SLOTS],xx=new int[ContactFrame.SLOTS],yy=new int[ContactFrame.SLOTS];
    private final int sequence;
    private final String session;
    private BluetoothAdapter adapter;
    private BluetoothHidDevice hid;
    private BluetoothDevice peer;
    private AlertDialog dialog;
    private boolean requested, permission, binding, registering, registered, forwarding, blocked;
    private byte[] approvedHost;
    private boolean trusted,persisted;
    private int mode=WAIT;
    private volatile long lastTick;
    private volatile int status=PREPARING;
    private volatile int activeMode=WAIT;
    private volatile boolean closed;

    NativeTouch(DisplayActivity screen,String session){
        this.screen=screen;this.session=session;this.sequence=screen.sequence;
    }
    // The Bluetooth picker is a window owned by the foreground viewer. It may
    // keep a running navigation lease, but it never grants input or a new lease.
    boolean pickerFocused(){
        if(!current()||mode!=WAIT||status!=PICK||dialog==null||!dialog.isShowing())return false;
        android.view.Window window=dialog.getWindow();
        android.view.View decor=window==null?null:window.peekDecorView();
        return decor!=null&&decor.isAttachedToWindow()&&decor.isShown()&&decor.hasWindowFocus();
    }
    void start(){new Thread(this::usbControl,"PadSide native handshake").start();}
    boolean current(){
        return !closed && screen.trial==this && screen.alive && screen.showing && screen.writer!=null
            && screen.sequence==sequence && screen.width>screen.height;
    }
    private void usbControl(){
        try(LocalSocket channel=new LocalSocket()){
            channel.connect(new LocalSocketAddress("padside_trial_"+session,LocalSocketAddress.Namespace.ABSTRACT));
            int uid=channel.getPeerCredentials().getUid();
            if(uid!=2000&&uid!=0)return;  // only the Android debug bridge
            channel.setSoTimeout(1400);
            DataInputStream input=new DataInputStream(channel.getInputStream());
            OutputStream output=channel.getOutputStream();
            output.write(("PS23"+session).getBytes(StandardCharsets.US_ASCII));
            boolean first=true;
            while(true){
                int word=input.readUnsignedByte();
                int cmd=word&63;
                if(cmd>HOLD||cmd==END)break;
                TouchTuning layout=(word&128)==0?null:new TouchTuning(
                    input.readUnsignedShort(),input.readUnsignedShort(),input.readUnsignedByte(),input.readUnsignedByte(),
                    screen.videoWidth(),screen.videoHeight());
                byte[] restore=(word&64)!=0?new byte[32]:null;
                if(restore!=null){
                    if(!first||cmd!=WAIT||layout==null||layout.remember)break;
                    input.readFully(restore);
                }
                first=false;
                lastTick=SystemClock.elapsedRealtime();
                if(!closed)screen.ui.post(()->command(cmd,layout,restore));
                int s=status;
                output.write(s | (activeMode<<4));
                if(s>=DENIED||closed)break;
            }
        }catch(IOException|RuntimeException ignored){}
        finally {screen.ui.post(()->stop(LOST));}
    }
    private void command(int cmd,TouchTuning layout,byte[] restore){
        if(!current()){stop(STALE);return;}
        if(layout!=null){
            if(tuning!=null&&(tuning.width!=layout.width||tuning.height!=layout.height)){stop(STALE);return;}
            tuning=layout;
            screen.pace=layout.pace;
        }
        if(tuning==null){stop(STALE);return;}
        if(!requested){
            if(!screen.touchReady()){stop(DENIED);return;}
            if(!screen.foreground||cmd!=WAIT){stop(STALE);return;}
            requested=true;approvedHost=restore;
            if(screen.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)==PackageManager.PERMISSION_GRANTED){
                pick();return;
            }
            if(approvedHost!=null){stop(DENIED);return;}
            dialog=new AlertDialog.Builder(screen).setTitle("试用系统触控")
                .setMessage("画面仍通过 USB 传输。平板将作为蓝牙触摸屏连接你选定的 Mac，期间平板可能无法使用蓝牙键鼠。仅在副屏测试通过并在 Mac 上确认后，才会启用全屏触控。\n\n切换到其他应用或拔掉 USB 线即可退出。")
                .setPositiveButton("继续",(d,i)->authorize()).setNegativeButton("取消",(d,i)->stop(STOPPED))
                .setOnCancelListener(d->stop(STOPPED)).show();
        }
        if(registered&&!screen.foreground){stop(STALE);return;}
        if(tuning.remember&&!persisted){
            if(mode!=LIVE||cmd!=LIVE||!registered||status!=READY||peer==null||
                    (approvedHost!=null&&!trusted)){stop(STALE);return;}
            try{
                String selected=encoded(host(peer));
                if(approvedHost!=null&&!selected.equals(encoded(approvedHost))){stop(STALE);return;}
                remember(selected);
                persisted=true;
            }catch(RuntimeException e){stop(STALE);return;}
        }
        if(cmd==mode)return;
        if(status!=READY||!screen.foreground){stop(STALE);return;}
        boolean permitted=(mode==WAIT&&cmd==TEST&&approvedHost==null)||
            (mode==WAIT&&cmd==HOLD&&approvedHost!=null&&trusted)||
            (mode==TEST&&cmd==HOLD)||(mode==HOLD&&cmd==LIVE);
        if(!permitted){stop(STALE);return;}
        screen.cancel();cancelPan();resetAim();
        if(sender==null){
            final BluetoothHidDevice channel=hid;
            final BluetoothDevice device=peer;
            if(!registered||channel==null||device==null){stop(LOST);return;}
            sender=new ReportPump(data->channel.sendReport(device,ContactFrame.INPUT,data),
                ()->screen.ui.post(()->stop(LOST)),()->{
                    try{android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_DISPLAY);}
                    catch(RuntimeException ignored){}
                });
        }
        sender.discardMotion();
        if(!frame.cancel(this::send)){stop(LOST);return;}
        forwarding=false;blocked=true;mode=cmd;activeMode=mode;
    }
    private void authorize(){
        if(!current())return;
        if(screen.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)==PackageManager.PERMISSION_GRANTED){
            pick();return;
        }
        permission=true;
        try{screen.requestPermissions(new String[]{Manifest.permission.BLUETOOTH_CONNECT},PERMISSION);}
        catch(RuntimeException e){stop(DENIED);}
    }
    void permissionResult(){
        if(!permission||!current())return;
        permission=false;
        if(screen.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)!=PackageManager.PERMISSION_GRANTED){
            stop(DENIED);return;
        }
        pick();
    }
    private SharedPreferences memory(){
        return screen.getSharedPreferences("verified_touch",android.content.Context.MODE_PRIVATE);
    }
    static void forget(DisplayActivity owner){
        owner.getSharedPreferences("verified_touch",android.content.Context.MODE_PRIVATE).edit().clear().apply();
    }
    private String profile(String digest){
        return digest+"|"+screen.videoWidth()+"x"+screen.videoHeight()+"|"+tuning.width+"x"+tuning.height;
    }
    private void remember(String digest){
        SharedPreferences prefs=memory();
        java.util.Set<String> records=new java.util.HashSet<>(prefs.getStringSet("hosts",java.util.Collections.emptySet()));
        String entry=profile(digest);
        if(records.contains(entry))return;
        if(records.size()>=64)return;
        records.add(entry);
        SharedPreferences.Editor edit=prefs.edit().putStringSet("hosts",records);
        if(digest.equals(prefs.getString("host","")))edit.remove("host");
        edit.apply();
    }
    private boolean remembered(String digest){
        SharedPreferences prefs=memory();
        if(prefs.getStringSet("hosts",java.util.Collections.emptySet()).contains(profile(digest)))return true;
        // Version 2 supported only this panel. The host still has to verify its
        // own saved display mode and request the exact bonded Bluetooth device.
        return screen.videoWidth()==2880 && screen.videoHeight()==1800 && digest.equals(prefs.getString("host",""));
    }
    static byte[] host(BluetoothDevice device){
        String mac=device.getAddress().replace(":","").replace("-","").toUpperCase(Locale.ROOT);
        if(!mac.matches("[0-9A-F]{12}")||mac.equals("000000000000")||mac.equals("020000000000")||
                mac.equals("FFFFFFFFFFFF"))throw new IllegalArgumentException("Bluetooth address");
        try{
            return MessageDigest.getInstance("SHA-256").digest(("PadSide/mac/v1:"+mac).getBytes(StandardCharsets.US_ASCII));
        }catch(NoSuchAlgorithmException e){throw new IllegalStateException(e);}
    }
    private static String encoded(byte[] digest){return Base64.encodeToString(digest,Base64.NO_WRAP);}
    private void restoreComputer(BluetoothDevice selected){
        if(!current()||!screen.foreground||approvedHost==null){stop(STALE);return;}
        try{
            if(selected.getBondState()!=BluetoothDevice.BOND_BONDED||
                    !MessageDigest.isEqual(host(selected),approvedHost)){stop(NO_PEER);return;}
            trusted=true;
            connect(selected);
        }catch(RuntimeException e){stop(DENIED);}
    }
    static String peerName(String label){
        if(label==null)return "";
        String clean=java.text.Normalizer.normalize(label,java.text.Normalizer.Form.NFKC)
                .replaceAll("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]"," ").trim().replaceAll(" +"," ");
        return clean.codePointCount(0,clean.length())<=42?clean:clean.substring(0,clean.offsetByCodePoints(0,42))+"…";
    }
    static boolean uniqueName(java.util.List<String> names,int selected){
        if(selected<0||selected>=names.size()||names.get(selected).isEmpty())return false;
        for(int i=0;i<names.size();i++)if(i!=selected&&names.get(i).equalsIgnoreCase(names.get(selected)))return false;
        return true;
    }
    private void pick(){
        if(!current())return;
        try{
            BluetoothManager manager=screen.getSystemService(BluetoothManager.class);
            adapter=manager==null?null:manager.getAdapter();
            if(adapter==null||!adapter.isEnabled()){stop(BLUETOOTH_OFF);return;}
            ArrayList<BluetoothDevice> peers=new ArrayList<>();
            ArrayList<String> names=new ArrayList<>();
            for(BluetoothDevice d:adapter.getBondedDevices()){
                BluetoothClass c=d.getBluetoothClass();
                if(c!=null&&c.getMajorDeviceClass()!=BluetoothClass.Device.Major.COMPUTER
                   &&c.getMajorDeviceClass()!=BluetoothClass.Device.Major.UNCATEGORIZED)continue;
                if(d.getType()==BluetoothDevice.DEVICE_TYPE_LE)continue;
                if(approvedHost!=null&&!MessageDigest.isEqual(host(d),approvedHost))continue;
                String name=peerName(d.getAlias());
                if(name.isEmpty())name=peerName(d.getName());
                if(name.isEmpty())continue;
                peers.add(d);names.add(name);
            }
            if(approvedHost!=null){
                if(peers.size()!=1){stop(NO_PEER);return;}
                BluetoothDevice selected=peers.get(0);
                if(remembered(encoded(approvedHost))){restoreComputer(selected);return;}
                status=PICK;
                dialog=new AlertDialog.Builder(screen).setTitle("记住这台 Mac？")
                    .setMessage("「"+names.get(0)+"」请求恢复已验证的系统直触。以后在 USB 连接、蓝牙配对和显示模式都匹配时，MorkSidePad 可自动恢复触控。切换应用或拔线即停止。")
                    .setPositiveButton("记住并连接",(d,i)->restoreComputer(selected))
                    .setNegativeButton("取消",(d,i)->stop(STOPPED))
                    .setOnCancelListener(d->stop(STOPPED)).show();
                return;
            }
            if(peers.isEmpty()){
                Toast.makeText(screen,"请让 Mac 的「系统设置 → 蓝牙」保持在最前方，在平板蓝牙设置中配对后再试。",Toast.LENGTH_LONG).show();
                stop(NO_PEER);return;
            }
            status=PICK;
            dialog=new AlertDialog.Builder(screen).setTitle("选择要使用系统直触的 Mac")
                .setItems(names.toArray(new String[0]),(d,i)->{
                    if(!uniqueName(names,i)){
                        Toast.makeText(screen,"有多台蓝牙电脑同名。请在平板的蓝牙设置中为它们分别改名，再重试。",Toast.LENGTH_LONG).show();
                        stop(NO_PEER);return;
                    }
                    connect(peers.get(i));
                })
                .setNeutralButton("找不到 Mac？",(d,i)->{
                    Toast.makeText(screen,"这里只列出已配对的电脑。请在 Mac 前台打开「系统设置 → 蓝牙」，用平板蓝牙设置配对后重试。",Toast.LENGTH_LONG).show();
                    stop(NO_PEER);
                })
                .setNegativeButton("取消",(d,i)->stop(STOPPED))
                .setOnCancelListener(d->stop(STOPPED)).show();
        }catch(RuntimeException e){stop(UNAVAILABLE);}
    }
    private void connect(BluetoothDevice device){
        if(!current()||!screen.foreground){stop(STALE);return;}
        status=CONNECTING;peer=device;
        try{
            if(device.getBondState()!=BluetoothDevice.BOND_BONDED){stop(NO_PEER);return;}
            binding=adapter.getProfileProxy(screen,listener,BluetoothProfile.HID_DEVICE);
            if(!binding)stop(UNAVAILABLE);
        }catch(RuntimeException e){stop(UNAVAILABLE);}
    }
    private final BluetoothProfile.ServiceListener listener=new BluetoothProfile.ServiceListener(){
        public void onServiceConnected(int profile,BluetoothProfile proxy){
            if(!current()||!screen.foreground||profile!=BluetoothProfile.HID_DEVICE){
                try{adapter.closeProfileProxy(profile,proxy);}catch(RuntimeException ignored){}
                stop(STALE);return;
            }
            hid=(BluetoothHidDevice)proxy;
            try(InputStream raw=screen.getResources().openRawResource(R.raw.padside_touch)){
                ByteArrayOutputStream buf=new ByteArrayOutputStream();
                byte[] block=new byte[1024];
                for(int n;(n=raw.read(block))!=-1;)buf.write(block,0,n);
                if(buf.size()==0||buf.size()+6>255){stop(UNAVAILABLE);return;}
                BluetoothHidDeviceAppSdpSettings config=new BluetoothHidDeviceAppSdpSettings(
                    "PadSide Touch","PadSide direct touch","PadSide",
                    BluetoothHidDevice.SUBCLASS2_DIGITIZER_TABLET,buf.toByteArray());
                // Request short best-effort delivery for the 32 byte HID reports.
                // A host may decline QoS. Keep the normal bonded profile usable.
                BluetoothHidDeviceAppQosSettings out=new BluetoothHidDeviceAppQosSettings(
                    BluetoothHidDeviceAppQosSettings.SERVICE_BEST_EFFORT,8000,64,16000,6500,
                    BluetoothHidDeviceAppQosSettings.MAX);
                try{registering=hid.registerApp(config,null,out,screen.getMainExecutor(),callback);}
                catch(IllegalArgumentException ignored){registering=false;}
                if(!registering)registering=hid.registerApp(config,null,null,screen.getMainExecutor(),callback);
                if(!registering)stop(UNAVAILABLE);
            }catch(IOException|RuntimeException e){stop(UNAVAILABLE);}
        }
        public void onServiceDisconnected(int profile){
            if(profile==BluetoothProfile.HID_DEVICE)stop(LOST);
        }
    };
    private final BluetoothHidDevice.Callback callback=new BluetoothHidDevice.Callback(){
        @Override public void onAppStatusChanged(BluetoothDevice plugged,boolean enabled){
            if(!current()||!enabled||!screen.foreground||hid==null){stop(UNAVAILABLE);return;}
            registered=true;
            try{
                if(plugged!=null&&!peer.equals(plugged)){stop(UNAVAILABLE);return;}
                int state=hid.getConnectionState(peer);
                if(state==BluetoothProfile.STATE_CONNECTED)status=READY;
                else if(state==BluetoothProfile.STATE_DISCONNECTED&&!hid.connect(peer))stop(LOST);
            }catch(RuntimeException e){stop(LOST);}
        }
        @Override public void onConnectionStateChanged(BluetoothDevice d,int state){
            if(!current())return;
            if(!peer.equals(d)){
                if(state==BluetoothProfile.STATE_CONNECTED)stop(UNAVAILABLE);
                return;
            }
            if(state==BluetoothProfile.STATE_CONNECTED&&registered)status=READY;
            if(state==BluetoothProfile.STATE_DISCONNECTED||state==BluetoothProfile.STATE_DISCONNECTING)stop(LOST);
        }
        @Override public void onVirtualCableUnplug(BluetoothDevice d){if(peer.equals(d))stop(LOST);}
        @Override public void onGetReport(BluetoothDevice d,byte type,byte id,int size){
            if(!current()||!peer.equals(d)||hid==null)return;
            try{
                if(type==BluetoothHidDevice.REPORT_TYPE_INPUT&&id==ContactFrame.INPUT){
                    hid.replyReport(d,type,id,ContactFrame.empty());
                }else hid.reportError(d,BluetoothHidDevice.ERROR_RSP_INVALID_RPT_ID);
            }catch(RuntimeException e){stop(LOST);}
        }
        @Override public void onSetReport(BluetoothDevice d,byte type,byte id,byte[] value){
            if(!current()||!peer.equals(d)||hid==null)return;
            try{hid.reportError(d,BluetoothHidDevice.ERROR_RSP_UNSUPPORTED_REQ);}
            catch(RuntimeException e){stop(LOST);}
        }
    };
    private boolean send(byte[] report){
        return sender!=null&&sender.offer(report,processingMove);
    }
    // A short classification window keeps taps and multi-touch on the
    // registered device. A quick vertical pan never emits a HID down/up.
    private final ScrollGate path=new ScrollGate();
    private final Runnable commitPress=this::pressDeadline;
    private void pressDeadline(){
        if(!path.waiting)return;
        if(!current()||!editorAllowed()||!forwarding||!screen.hasWindowFocus()||
           !screen.foreground||SystemClock.elapsedRealtime()-lastTick>950){abandon();return;}
        long left=path.downAt+ScrollGate.WAIT_MS-SystemClock.uptimeMillis();
        if(path.vertical && left>0){screen.ui.postDelayed(commitPress,Math.min(left,ScrollGate.WAIT_MS));return;}
        commitHid(screen.canvas.getWidth(),screen.canvas.getHeight());
    }
    private void commitHid(int w,int h){
        screen.ui.removeCallbacks(commitPress);
        path.reset();
        try{
            ids[0]=path.key;xx[0]=gesture.x(path.x,w);yy[0]=gesture.y(path.y,h);
            if(!frame.snapshot(1,ids,xx,yy,this::send))stop(LOST);
        }catch(IllegalArgumentException ex){abandon();}
    }
    private void pan(int kind,float x,float y,int w,int h,long at){
        if(!current())return;
        screen.offer(DisplayActivity.contact(kind,1,DisplayActivity.norm(x,w),DisplayActivity.norm(y,h),at).array());
    }
    private void cancelPan(){
        screen.ui.removeCallbacks(commitPress);
        if(path.scrolling&&screen.sequence==sequence&&screen.writer!=null)
            screen.offer(DisplayActivity.contact(ScrollGate.CANCEL,1,0,0,SystemClock.uptimeMillis()).array());
        path.reset();
    }
    private boolean quick(MotionEvent e,int action,int w,int h){
        final int count=e.getPointerCount(),key=e.getPointerId(0);
        final float x=e.getX(),y=e.getY();
        final long time=e.getEventTime();
        if(action==MotionEvent.ACTION_DOWN){
            if(!gesture.quickScroll || count!=1 || !path.start(key,x,y,w,h,time))return false;
            if(gesture.feedback)screen.feedback.start(x,y);
            screen.ui.postDelayed(commitPress,ScrollGate.STILL_MS);
            return true;
        }
        if(path.waiting){
            if(action==MotionEvent.ACTION_MOVE && count==1 && path.classify(key,x,y,h,time)){
                screen.ui.removeCallbacks(commitPress);
                screen.feedback.clear();
                pan(ScrollGate.START,path.x,path.y,w,h,path.downAt);
            }else if(path.waiting && action==MotionEvent.ACTION_MOVE && count==1)return true;
            else{
                commitHid(w,h);
                return closed || blocked;
            }
        }
        if(!path.scrolling)return false;
        if(count!=1 || path.key!=key || (action!=MotionEvent.ACTION_MOVE&&action!=MotionEvent.ACTION_UP)){
            abandon();return true;
        }
        if(action==MotionEvent.ACTION_UP){
            pan(ScrollGate.END,x,y,w,h,time);
            path.reset();forwarding=false;
        }else pan(ScrollGate.MOVE,x,y,w,h,time);
        return true;
    }
    private void resetAim(){
        if(aim.active())screen.menuLens.hide();
        aim.cancel();
    }
    private boolean menu(MotionEvent e,int w,int h){
        int action=e.getActionMasked();
        if(action==MotionEvent.ACTION_DOWN && gesture.menu!=0 &&
           aim.start(e.getX(),e.getY(),w,h,gesture.menuPixels(h))){
            screen.menuLens.begin(aim.x(),gesture.menuPixels(h));
            return true;
        }
        if(!aim.active())return false;
        if(e.getPointerCount()!=1||e.getToolType(0)!=MotionEvent.TOOL_TYPE_FINGER||
           (action!=MotionEvent.ACTION_MOVE&&action!=MotionEvent.ACTION_UP)||
           !aim.move(e.getX(),e.getY(),action==MotionEvent.ACTION_UP)){
            screen.menuLens.hide();abandon();return true;
        }
        if(action==MotionEvent.ACTION_MOVE){
            screen.menuLens.move(aim.x(),aim.moved());return true;
        }
        ids[0]=e.getPointerId(0);
        xx[0]=gesture.x(aim.x(),w);yy[0]=gesture.y(aim.y(),h);
        if(gesture.feedback)screen.feedback.start(aim.x(),aim.y());
        resetAim();forwarding=false;
        // A tap at the confirmed position, with no dwell or synthetic travel.
        if(!frame.snapshot(1,ids,xx,yy,this::send)||!frame.snapshot(0,ids,xx,yy,this::send))stop(LOST);
        return true;
    }
    // Only complete, newly started finger sequences can cross the mode boundary.
    boolean gestureReady(){
        return !closed && current() && ((mode==LIVE && activeMode==LIVE &&
            SystemClock.elapsedRealtime()-lastTick<=950) || (mode==WAIT && approvedHost==null));
    }
    void releaseForGesture(){if(mode==LIVE && !closed)abandon();}
    boolean live(){return mode==LIVE && activeMode==LIVE && current();}
    boolean editorAllowed(){return live() && !blocked;}
    boolean touch(MotionEvent e){
        if(closed)return false;
        if(mode==WAIT)return approvedHost!=null;
        if(!current()||!screen.foreground||!screen.hasWindowFocus()||SystemClock.elapsedRealtime()-lastTick>950){
            stop(STALE);return true;
        }
        if(mode==HOLD)return true;
        int action=e.getActionMasked();
        if(action==MotionEvent.ACTION_DOWN){
            cancelPan();resetAim();gesture=tuning;
            if(mode==LIVE && gesture!=null && gesture.quickScroll)
                screen.offer(DisplayActivity.contact(ScrollGate.CANCEL,1,0,0,e.getEventTime()).array());
            if(!frame.cancel(this::send)){stop(LOST);return true;}
            blocked=false;forwarding=true;screen.canvas.requestUnbufferedDispatch(e);
        }
        if(!forwarding||blocked)return true;
        int n=e.getPointerCount();
        if(action==MotionEvent.ACTION_CANCEL||n<1||n>ContactFrame.SLOTS||(e.getFlags()&
                (MotionEvent.FLAG_CANCELED|MotionEvent.FLAG_WINDOW_IS_OBSCURED|MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED))!=0){
            abandon();return true;
        }
        if(action!=MotionEvent.ACTION_DOWN&&action!=MotionEvent.ACTION_MOVE&&action!=MotionEvent.ACTION_UP
            &&action!=MotionEvent.ACTION_POINTER_DOWN&&action!=MotionEvent.ACTION_POINTER_UP){
            abandon();return true;
        }
        int lifted=(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_POINTER_UP)?e.getActionIndex():-1;
        int w=screen.canvas.getWidth(),h=screen.canvas.getHeight();
        int used=0;
        try{
            if(gesture==null||w<=h||e.getToolType(0)!=MotionEvent.TOOL_TYPE_FINGER){abandon();return true;}
            if(mode==LIVE&&menu(e,w,h))return true;
            if(mode==LIVE&&gesture.quickScroll){
                for(int i=0;i<n;i++){
                    if(e.getToolType(i)!=MotionEvent.TOOL_TYPE_FINGER){abandon();return true;}
                    ContactFrame.scale(e.getX(i),w);ContactFrame.scale(e.getY(i),h);
                }
                if(quick(e,action,w,h))return true;
            }
            for(int i=0;i<n;i++){
                if(e.getToolType(i)!=MotionEvent.TOOL_TYPE_FINGER){abandon();return true;}
                if(mode==TEST&&!ContactFrame.inTestArea(ContactFrame.scale(e.getX(i),w),
                        ContactFrame.scale(e.getY(i),h))){abandon();return true;}
                int x=gesture.x(e.getX(i),w),y=gesture.y(e.getY(i),h);
                int key=e.getPointerId(i);
                if(i==lifted)frame.beforeLift(key,x,y);
                else {ids[used]=key;xx[used]=x;yy[used]=y;used++;}
            }
        }catch(IllegalArgumentException badAxis){abandon();return true;}
        if(mode==LIVE&&gesture.feedback){
            if(action==MotionEvent.ACTION_DOWN)screen.feedback.start(e.getX(),e.getY());
            else if(n>1||action==MotionEvent.ACTION_MOVE)screen.feedback.clear();
        }
        processingMove=action==MotionEvent.ACTION_MOVE;
        boolean ok=frame.snapshot(used,ids,xx,yy,this::send);
        processingMove=false;
        if(!ok)stop(LOST);
        if(action==MotionEvent.ACTION_UP)forwarding=false;
        return true;
    }
    private void abandon(){
        cancelPan();blocked=true;forwarding=false;resetAim();screen.feedback.clear();
        if(sender!=null)sender.discardMotion();
        if(!frame.cancel(this::send))stop(LOST);
    }
    void lostFocus(){if(mode!=WAIT)stop(STALE);}
    void pause(){if(!permission)stop(STALE);}
    void stop(int reason){
        if(closed)return;
        cancelPan();status=reason;closed=true;
        if(dialog!=null&&dialog.isShowing())dialog.dismiss();
        if(mode!=WAIT)screen.cancel();
        screen.pace=RenderClock.AUTO;resetAim();
        if(sender!=null)sender.discardMotion();
        frame.cancel(this::send);
        if(sender!=null){sender.finish();sender=null;}
        if(hid!=null){
            if(registered&&peer!=null)try{hid.disconnect(peer);}catch(RuntimeException ignored){}
            if(registering)try{hid.unregisterApp();}catch(RuntimeException ignored){}
            if(binding)try{adapter.closeProfileProxy(BluetoothProfile.HID_DEVICE,hid);}catch(RuntimeException ignored){}
        }
        hid=null;registered=false;
        if(screen.trial==this)screen.trial=null;
    }
}
