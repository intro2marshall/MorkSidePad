package local.padside.touch;

import android.app.Activity;
import android.app.ActivityManager;
import android.provider.Settings;
import android.app.KeyguardManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.graphics.*;
import android.media.MediaCodec;
import android.net.wifi.WifiManager;
import android.util.Log;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.net.*;
import java.util.*;
import java.nio.ByteBuffer;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicBoolean;

// Client for the PadSide extension desktop. It sends contacts from its own
// SurfaceView only. Playback is opt-in. AirPlay standby is a separate opt-in receiver.
public final class DisplayActivity extends Activity implements SurfaceHolder.Callback {
    static final String TAG="PadSideTouch";
    final Handler ui=new Handler(Looper.getMainLooper());
    final ScheduledExecutorService ping=Executors.newSingleThreadScheduledExecutor();
    final Object outputLock=new Object();
    final Object inputLock=new Object();
    private final LinkedBlockingDeque<Outbound> out=new LinkedBlockingDeque<>(128);
    final AtomicBoolean keyRequested=new AtomicBoolean();
    volatile NativeTouch trial;
    private PadAudio audio;
    private PadEditor editor;
    private GestureInput gestures;
    void hideEditor(){if(editor!=null)editor.close(true);}
    private boolean gestureSurface(){
        android.app.KeyguardManager keyguard=getSystemService(android.app.KeyguardManager.class);
        return gestures!=null && gestures.armed() && fullPanel() &&
            !isFinishing() && !isDestroyed() && keyguard!=null && !keyguard.isKeyguardLocked();
    }
    boolean canAdjustGestures(){return touchReady() && gestureSurface();}
    boolean canKeepPickerLease(){
        return foreground && touchEnabled && !controlsVisible() && trial!=null &&
            trial.pickerFocused() && gestureSurface();
    }
    void sendGesture(int epoch,byte[] packet){
        synchronized(transportLock){
            if(epoch==sequence && writer!=null && showing && touchReady() &&
               renderedEpoch==epoch && socket!=null && !socket.isClosed())offer(packet);
        }
    }
    private volatile LanVideoWatch watch;
    private volatile LanScreenLock lockNotice;
    private boolean screenRegistered;
    private final BroadcastReceiver screenState=new BroadcastReceiver(){
        @Override public void onReceive(Context context,Intent intent){
            if(Intent.ACTION_SCREEN_OFF.equals(intent.getAction())){
                if(!screenUnlocked()){
                    mayOpenUsb=false;
                    transitionUntil=0;
                    retainedUsb=null;
                }
                pauseVideo(true);
                if(pendingUSB!=null)rejectUSB("屏幕已锁定，本次 USB 请求已取消。");
                lan.screenOff();
            }else{
                lan.refreshResume();
                resumeLinks();
                // Keyguard may finish its transition after the broadcast.
                ui.postDelayed(()->{if(!isDestroyed()){lan.refreshResume();resumeLinks();}},350);
            }
        }
    };
    boolean screenUnlocked(){
        try{
            PowerManager power=getSystemService(PowerManager.class);
            KeyguardManager guard=getSystemService(KeyguardManager.class);
            return power!=null && power.isInteractive() && guard!=null &&
                !guard.isKeyguardLocked() && !guard.isDeviceLocked();
        }catch(RuntimeException unavailable){return false;}
    }
    private boolean screenLocked(){
        try{
            PowerManager power=getSystemService(PowerManager.class);
            KeyguardManager guard=getSystemService(KeyguardManager.class);
            return (power!=null&&!power.isInteractive()) ||
                (guard!=null&&(guard.isKeyguardLocked()||guard.isDeviceLocked()));
        }catch(RuntimeException unavailable){return false;}
    }
    private void pauseVideo(boolean off){
        LanScreenLock notice=lockNotice;
        if(!wireless || notice==null || notice.link!=socket || isFinishing() || isChangingConfigurations())return;
        boolean locked=screenLocked();
        // A delayed broadcast must not stop a fresh, interactive session.
        if(off&&!notice.ending()&&!locked)return;
        notice.pause(off||locked,this::screenLocked);
        showing=false;
    }
    void disableNextResume(){
        LanScreenLock notice=lockNotice;
        if(notice!=null)notice.disableResume();
    }
    private boolean ending(Socket link){
        LanScreenLock notice=lockNotice;
        return notice!=null && notice.link==link && notice.ending();
    }
    boolean isWireless(){return wireless;}
    private LanEndpoint lan;
    private TabletHome home;
    private android.content.SharedPreferences preferences;
    private volatile PanelProfile panel, streaming;
    private volatile FrameTelemetry telemetry;
    private volatile int limit=PanelProfile.MAX_RATE, fallbackLimit=PanelProfile.MAX_RATE;
    private volatile int allowedCodecs=3;
    private volatile boolean touchEnabled=true, rippleEnabled=true, highRefresh=true, disconnected;
    private ProjectionLease lease;
    private volatile String decoderProblem="";
    private int overloaded, renderedFps;
    private long measuredAt;
    private String currentComputer="";
    private Intent pendingUSB;
    // The system can recreate a singleTask Activity from its original launch
    // intent, even after setIntent() or a USB -> Wi-Fi -> USB switch. Never
    // restore the cable, a permission prompt or a touch trial from that intent.
    private static final String WAIT_FOR="morksidepad.waitFor";
    private static final long REBUILD_MS=6000;
    private static final class UsbContinuation {
        final int port,limit;
        final String computer,selected;
        final long until;
        UsbContinuation(int port,int limit,String computer,String selected,long until){
            this.port=port;this.limit=limit;this.computer=computer;this.selected=selected;this.until=until;
        }
    }
    private UsbContinuation retainedUsb;
    private long transitionUntil, continuingUntil;
    private volatile boolean mayOpenUsb;
    private long approvalUntil;
    private final Runnable expireUSB=this::expireUSBRequest;
    private final Object transportLock=new Object();
    private volatile boolean wireless;
    private Socket incoming, reserved;
    private boolean fastWifi;
    private int renderedEpoch=-1;
    private boolean hasUSBPort(){return port>1024 && port<=65535;}
    // The main process can host an idle wireless listener without owning a
    // display. A paused USB viewer can still have a live transport.
    private static volatile java.lang.ref.WeakReference<DisplayActivity> viewer=new java.lang.ref.WeakReference<>(null);
    static void airPlayStarted(){
        DisplayActivity page=viewer.get();
        if(page!=null)page.ui.post(page.lan::clearResume);
    }
    static boolean displayBusy(){
        DisplayActivity page=viewer.get();
        if(page==null)return false;
        synchronized(page.transportLock){
            Socket link=page.socket;
            return page.showing||page.trial!=null||page.reserved!=null||page.incoming!=null||
                page.writer!=null||(link!=null&&!link.isClosed())||
                (!page.wireless&&page.hasUSBPort()&&(page.foreground||page.alive&&page.surface!=null));
        }
    }
    // The Activity can retain its USB port while displaying a wireless stream.
    boolean usbVideo(){
        Socket video=socket;
        return !wireless && alive && showing && hasUSBPort() && writer!=null && video!=null &&
            !(video instanceof javax.net.ssl.SSLSocket) && video.isConnected() &&
            !video.isClosed() && video.getPort()==port;
    }
    boolean wirelessRendered(int epoch){
        synchronized(transportLock){
            Socket peer=socket;
            return wireless && showing && alive && foreground && writer!=null && epoch==sequence &&
                renderedEpoch==epoch && peer instanceof javax.net.ssl.SSLSocket && !peer.isClosed();
        }
    }
    boolean usbRendered(){
        synchronized(transportLock){
            Surface s=surface;
            return usbVideo() && renderedEpoch==sequence && s!=null && s.isValid();
        }
    }
    boolean controlsVisible(){return home!=null && home.getVisibility()==View.VISIBLE;}
    boolean touchReady(){return touchEnabled && !controlsVisible() && foreground && hasWindowFocus();}
    int videoWidth(){PanelProfile value=streaming;return value==null?width:value.width;}
    int videoHeight(){PanelProfile value=streaming;return value==null?height:value.height;}
    private boolean fullPanel(){
        PanelProfile physical=panel;
        return physical!=null && width>=320 && height>=320 && !isInMultiWindowMode() &&
            !isInPictureInPictureMode() && Math.abs(Math.max(width,height)/(double)Math.min(width,height)-
                    physical.width/(double)physical.height)<.02;
    }
    private void wakeVideo(){synchronized(transportLock){transportLock.notifyAll();}}
    private String computerName(String id){
        for(LanEndpoint.Host item:lan.hosts())if(item.id.equals(id))return item.name;
        return "Mac";
    }
    private String panelInfo(){
        PanelProfile value=panel;
        return DisplayCaps.product() + (value==null ? "" : "    ·    "+value.width+" × "+value.height+
            "    ·    "+value.ratesText(" / ")+" Hz");
    }
    private void updateHome(){
        ArrayList<TabletHome.Computer> items=new ArrayList<>();
        for(LanEndpoint.Host item:lan.hosts())items.add(new TabletHome.Computer(item.id,item.name));
        home.values(items,lan.selectedId(),touchEnabled,rippleEnabled,highRefresh,panelInfo());
    }
    void lanPairsChanged(){
        if(isDestroyed()||isFinishing()||home==null)return;
        if(!showing){
            // Renaming or removing an unselected computer does not undo an
            // explicit disconnect. Selecting or pairing is an affirmative action.
            if(home.pairingPage())disconnected=false;
            updateHome();
            if(foreground&&lan.paired()&&!hasUSBPort())waitForMac();
        }
    }
    private void endTouchWindow(){
        FrameTelemetry counter=telemetry;
        if(counter!=null)counter.touch(false,System.nanoTime());
        touchedUntil=0;
    }
    private void showControls(){
        if(!showing||!foreground||!screenUnlocked())return;
        editor.close(true);gestures.abort();gestures.deck.close();cancel();
        if(trial!=null)trial.releaseForGesture();
        endTouchWindow();
        String mode=wireless?"Wi-Fi":"USB";
        String input=!touchEnabled?"仅显示画面":trial!=null&&trial.live()?"蓝牙系统直触":"兼容触控";
        String stats=SystemClock.elapsedRealtime()-measuredAt<5000&&measuredAt>0?"    ·    近期渲染 "+renderedFps+" fps":"";
        android.view.Display screen=DisplayCaps.current(this);
        String refresh=screen==null?"":"    ·    "+Math.round(screen.getRefreshRate())+" Hz";
        home.session(mode+"    ·    "+videoWidth()+" × "+videoHeight()+refresh+stats+"    ·    "+input,
            gestures.armed());
    }
    private void stopByUser(){
        LanScreenLock notice=lockNotice;
        if(notice!=null&&notice.link==socket&&wirelessRendered(sequence))notice.stopWithoutResume();
        disconnect("");
    }
    private void disconnect(String message){
        clearUSBRequest();
        retainedUsb=null;continuingUntil=0;
        disconnected=true;
        endTrial();gestures.stop();editor.reset();cancel();audio.stop();
        lan.close();clearIncoming();
        synchronized(transportLock){
            showing=false;renderedEpoch=-1;wireless=true;
            port=0;currentComputer="";
            setIntent(new Intent(this,DisplayActivity.class));
            transportLock.notifyAll();
        }
        close();
        lease.close();
        DisplayCaps.clear(getWindow(),surface);
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        updateHome();home.disconnected(message);
    }
    private void action(TabletHome.Event event,String id,String value){
        if(!foreground||!hasWindowFocus()||!screenUnlocked()||isFinishing()||isDestroyed())return;
        boolean enabled=Boolean.parseBoolean(value);
        switch(event){
            case CONTINUE:
                if(showing)home.connected();else disconnect("");
                return;
            case DISCONNECT:stopByUser();return;
            case GESTURES:
                if(!showing||!touchEnabled)return;
                home.connected();
                if(!gestures.open(false)){
                    showControls();
                    home.status("当前连接无法使用平板手势。请检查 Mac 上的触控设置。");
                }
                return;
            case TOUCH:
                touchEnabled=enabled;preferences.edit().putBoolean("touch",enabled).apply();
                if(!enabled){cancel();endTrial();editor.close(true);gestures.abort();}
                if(showing&&controlsVisible())showControls();
                return;
            case RIPPLE:
                rippleEnabled=enabled;preferences.edit().putBoolean("ripple",enabled).apply();return;
            case REFRESH:
                highRefresh=enabled;preferences.edit().putBoolean("high",enabled).apply();return;
            case CANCEL_PAIR:
                lan.cancelPair();if(disconnected)lan.close();return;
            case REJECT_USB:
                rejectUSB("已取消 USB 请求，保留当前选择。");
                return;
            case ACCEPT_USB:
                Intent candidate=pendingUSB;
                if(candidate!=null&&awaitingUSB(candidate.getIntExtra("port",0))){
                    clearUSBRequest();
                    beginUSB(candidate);
                }
                return;
            default:break;
        }
        if(displayBusy()||lan.pairing()){
            home.status("正在处理连接，请稍后重试。");return;
        }
        switch(event){
            case SELECT:
                disconnected=false;
                allowedCodecs=3;fallbackLimit=PanelProfile.MAX_RATE;decoderProblem="";
                home.waiting("正在等待 "+computerName(id)+" 连接…");
                lan.select(id);
                if(!lan.selectedId().equals(id)){home.disconnected("未能切换电脑，请重试。");return;}
                waitForMac();break;
            case REMOVE:lan.forget(id);break;
            case RENAME:lan.rename(id,value);break;
            case PAIR:lan.pairWireless();break;
            case STANDBY:startActivity(new Intent(this,AirStandbySettings.class));break;
            case AIRPLAY:
                lan.close();clearIncoming();cancel();
                startActivity(AirTouchLink.receiver(this));break;
            case RESET_TOUCH:
                NativeTouch.forget(this);
                Toast.makeText(this,"已清除本机的直触记录。",Toast.LENGTH_SHORT).show();
                break;
            default:break;
        }
    }
    private static void endSocket(Socket s){
        if(s==null)return;
        if(s instanceof javax.net.ssl.SSLSocket && Looper.myLooper()==Looper.getMainLooper()){
            new Thread(()->endSocket(s),"padside close").start();
            return;
        }
        try{s.close();}catch(IOException|RuntimeException ignored){}
    }
    private void clearIncoming(){
        Socket pending;
        synchronized(transportLock){pending=incoming;incoming=null;reserved=null;}
        endSocket(pending);
        if(socket==null&&!hasUSBPort()&&lease!=null)lease.close();
    }
    void lanStatus(String text){
        if(isDestroyed()||showing||home==null)return;
        if(pendingUSB!=null)return;
        if(!lan.pairing())home.pairingEnded();
        home.status(text);
    }
    private void waitForMac(){
        if(!foreground||showing||disconnected||pendingUSB!=null||(!wireless&&hasUSBPort())||
                !lan.paired()||lan.pairing()||isDestroyed()||isFinishing()||!screenUnlocked())return;
        if(!fullPanel()||surface==null||!surface.isValid()){
            lan.refreshResume();
            if(width>0&&height>0)lanStatus("请将 MorkSidePad 切到全屏后重试。");
            return;
        }
        if(!wireless){
            wireless=true;
            endSocket(socket);
        }
        startVideo();
        lan.open();
    }
    // UI-thread reservation. Do not expose a socket to the video loop before
    // its TLS owner has finished writing the one-byte video acknowledgement.
    private boolean canReceiveLan(){
        Surface target=surface;
        return foreground && hasWindowFocus() && screenUnlocked() && !disconnected && pendingUSB==null &&
            (!controlsVisible()||!home.protectedPage()) && fullPanel() && alive && !isDestroyed() &&
            target!=null && target.isValid() && incoming==null &&
            (!(socket instanceof javax.net.ssl.SSLSocket) || socket.isClosed());
    }
    // Only the original singleTask viewer may be brought back. No new task,
    // no keyguard dismissal and no content while the window is in the background.
    boolean canReturnLan(){
        if(foreground || !wireless || !alive || showing || isDestroyed() || isFinishing() ||
           isChangingConfigurations() || isInMultiWindowMode() || isInPictureInPictureMode() ||
           !screenUnlocked() || android.os.Build.VERSION.SDK_INT<33)return false;
        synchronized(transportLock){
            if(socket!=null || writer!=null || trial!=null || incoming!=null || reserved!=null)return false;
        }
        try{return Settings.canDrawOverlays(this);}catch(RuntimeException denied){return false;}
    }
    boolean bringBackLan(){
        if(!canReturnLan())return false;
        try{
            ActivityManager manager=getSystemService(ActivityManager.class);
            for(ActivityManager.AppTask task:manager.getAppTasks()){
                ActivityManager.RecentTaskInfo info=task.getTaskInfo();
                if(info!=null && info.taskId==getTaskId() && getComponentName().equals(info.topActivity)){
                    task.moveToFront();
                    return true;
                }
            }
        }catch(RuntimeException blocked){return false;}
        return false;
    }
    boolean canResumeLan(Socket peer){
        if(!wireless || showing || isFinishing() || isChangingConfigurations() || !screenUnlocked())return false;
        synchronized(transportLock){
            return socket==null && writer==null && trial==null && canReceiveLan() &&
                (reserved==null || reserved==peer);
        }
    }
    boolean reserveLan(Socket peer){
        synchronized(transportLock){
            if(reserved!=null || peer.isClosed() || !canReceiveLan() || !lease.enter())return false;
            reserved=peer;
            return true;
        }
    }
    void releaseLan(Socket peer){
        synchronized(transportLock){
            if(reserved==peer){
                reserved=null;
                if(socket==null&&incoming==null&&!hasUSBPort())lease.close();
            }
        }
    }
    void lanAccepted(Socket peer,boolean highRefresh){
        Socket old;
        synchronized(transportLock){
            if(reserved!=peer || peer.isClosed() || !canReceiveLan()){endSocket(peer);return;}
            reserved=null;
            old=socket;
            wireless=true;
            port=0;retainedUsb=null;continuingUntil=0;
            showing=false;
            fastWifi=highRefresh;
            // A previous USB ceiling or failed decoder never belongs to a new peer.
            fallbackLimit=PanelProfile.MAX_RATE;allowedCodecs=3;decoderProblem="";
            incoming=peer;
            currentComputer=lan.selectedId();
            transportLock.notifyAll();
        }
        // Both sides have verified the peer. USB may be closed only now.
        setIntent(new Intent(this,DisplayActivity.class));
        lan.clearResume();
        endTrial();audio.stop();editor.reset();cancel();
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        home.waiting("正在连接 "+computerName(currentComputer)+"…");
        endSocket(old);
    }
    private void startVideo(){
        if(alive || width<320 || height<320 || (!wireless && !hasUSBPort()))return;
        alive=true;startSampling();
        new Thread(this::sendLoop,"padside touch").start();
        new Thread(this::receive,"padside video").start();
        ping.scheduleAtFixedRate(()->{
            if(!alive||writer==null||ending(socket))return;
            Socket current=socket;
            LanVideoWatch health=watch;
            if(wireless && current!=null && health!=null && foreground){
                LanVideoWatch.Action action=health.check(SystemClock.elapsedRealtime());
                if(health==watch && current==socket){
                    if(action==LanVideoWatch.Action.RECONNECT){
                        Log.i(TAG,"Wireless presentation stalled; reconnecting");
                        if(!ending(current))endSocket(current);
                        return;
                    }
                    if(action==LanVideoWatch.Action.REFRESH){
                        Log.i(TAG,"Wireless presentation stalled; requesting full frame");
                        offer(message(4,0).array());
                    }
                }
            }
            offer(message(5,8).putLong(SystemClock.elapsedRealtimeNanos()/1000).array());
        },350,650,TimeUnit.MILLISECONDS);
    }
    // Android delivers singleTask intents between onPause and onResume.
    void startTrial(String id,int epoch,int attempts){
        if(!touchEnabled||controlsVisible()||!alive||!showing||trial!=null||sequence!=epoch||
            width<=height||!fullPanel()||attempts<1)return;
        if(!foreground||!hasWindowFocus()){
            ui.postDelayed(()->startTrial(id,epoch,attempts-1),100);return;
        }
        trial=new NativeTouch(this,id);
        trial.start();
    }
    volatile int port;
    volatile boolean alive,foreground,showing;
    volatile int width,height;
    volatile Socket socket;
    volatile DataOutputStream writer;
    volatile Surface surface;
    SurfaceView canvas;
    Response feedback;
    MenuLens menuLens;
    volatile int pace=RenderClock.AUTO;
    volatile long touchedUntil;
    private volatile long panelEpoch,period=RenderClock.PERIOD;
    private volatile long lastFrame;
    // Ask the Android compositor for a nearby presentation time on this
    // display. The video thread never waits for an Activity frame callback.
    private final Runnable samplePanel=new Runnable(){
        public void run(){
            if(!alive||!foreground)return;
            if(android.os.Build.VERSION.SDK_INT>=33 && System.nanoTime()-lastFrame<600*RenderClock.MS)
                Timeline.read(DisplayActivity.this);
            ui.postDelayed(this,225);
        }
    };
    private static final class Timeline {
        static void read(DisplayActivity owner){
            Choreographer.getInstance().postVsyncCallback(data->{
                if(!owner.alive||!owner.foreground)return;
                Choreographer.FrameTimeline[] frames=data.getFrameTimelines();
                if(frames.length<2)return;
                long span=frames[1].getExpectedPresentationTimeNanos()-frames[0].getExpectedPresentationTimeNanos();
                if(span<4_000_000L||span>34*RenderClock.MS)return;
                owner.period=span;
                owner.panelEpoch=data.getPreferredFrameTimeline().getExpectedPresentationTimeNanos();
            });
        }
    }
    private void startSampling(){
        ui.removeCallbacks(samplePanel);
        if(android.os.Build.VERSION.SDK_INT>=33)ui.postDelayed(samplePanel,120);
    }
    int sentWidth,sentHeight;
    volatile int sequence=0;
    boolean handDown=false;
    private static String usbId(Intent request){
        String id=request.getStringExtra("computer_id");
        return id!=null&&id.matches("[0-9A-F]{12}")?id:"";
    }
    // Only the one-shot return command verified by LanEndpoint may switch a
    // live wireless viewer. No activity extra or short display ID is a proof.
    boolean acceptWiredReturn(Socket from,int epoch,int viewerPort,int maxFps){
        if(Looper.myLooper()!=Looper.getMainLooper()||viewerPort<=1024||viewerPort>65535||
           (maxFps!=0&&(maxFps<30||maxFps>PanelProfile.MAX_RATE))||from==null||
           !foreground||!hasWindowFocus()||!screenUnlocked()||!fullPanel()||isFinishing()||
           isDestroyed()||isChangingConfigurations()||controlsVisible()||pendingUSB!=null||
           trial!=null||lan.pairing()||disconnected)return false;
        synchronized(transportLock){
            if(!alive||from!=socket||!wirelessRendered(epoch)||ending(from)||
                    incoming!=null||reserved!=null||surface==null||!surface.isValid()||
                    currentComputer.isEmpty()||!currentComputer.equals(lan.selectedId())||!lease.enter())return false;
            // Invalidate the old decoder and any delayed controls before the
            // reader exits. Keep the projection lease until USB also exits.
            ++sequence;renderedEpoch=-1;showing=false;
            port=viewerPort;wireless=false;fastWifi=false;
            limit=PanelProfile.limit(maxFps);
            fallbackLimit=PanelProfile.MAX_RATE;allowedCodecs=3;decoderProblem="";
            transportLock.notifyAll();
        }
        setIntent(new Intent(this,DisplayActivity.class).putExtra("port",viewerPort)
                .putExtra("max_fps",maxFps).putExtra("computer_id",currentComputer));
        disableNextResume();lan.close();gestures.stop();editor.reset();cancel();audio.stop();
        home.waiting("正在切换到 USB 副屏…");
        endSocket(from);
        return true;
    }
    // One pending USB proposal. Only an exact matching port may be probed or
    // cancelled by the shell. No broadcast is allowed to approve a request.
    private void requestUSB(Intent candidate){
        clearUSBRequest();
        pendingUSB=new Intent(candidate);
        setIntent(new Intent(this,DisplayActivity.class));
        approvalUntil=SystemClock.elapsedRealtime()+45000L;
        ui.postDelayed(expireUSB,45000L);
        home.incomingUsb(usbPrompt());
    }
    private void clearUSBRequest(){
        ui.removeCallbacks(expireUSB);
        pendingUSB=null;approvalUntil=0;
    }
    private void rejectUSB(String message){
        if(pendingUSB==null)return;
        clearUSBRequest();
        if(isFinishing()||isDestroyed()||showing||hasUSBPort())return;
        home.disconnected(message);
        if(foreground&&screenUnlocked())waitForMac();
    }
    private void expireUSBRequest(){
        if(pendingUSB==null)return;
        long remaining=approvalUntil-SystemClock.elapsedRealtime();
        if(remaining>0){ui.postDelayed(expireUSB,remaining);return;}
        rejectUSB("USB 请求已超时，请在 Mac 上重新连接。");
    }
    boolean awaitingUSB(int proposedPort){
        if(pendingUSB!=null&&SystemClock.elapsedRealtime()>=approvalUntil)expireUSBRequest();
        return pendingUSB!=null&&proposedPort>1024&&proposedPort<=65535&&
            pendingUSB.getIntExtra("port",0)==proposedPort&&!showing&&!hasUSBPort()&&
            !isDestroyed()&&!isFinishing();
    }
    void cancelWaitingUSB(int proposedPort){
        if(awaitingUSB(proposedPort))rejectUSB("Mac 已取消 USB 请求，保留当前选择。");
    }
    private boolean confirmUSB(String id){
        if(lan.hosts().isEmpty())return false;
        return id.isEmpty()||!lan.selectedId().equals(id);
    }
    private String usbPrompt(){
        String selected=lan.selectedId();
        return (selected.isEmpty()?"尚未选择电脑。":"当前选择的是 "+computerName(selected)+"。")+
                "请在 45 秒内确认 USB 数据线连接的是你信任的电脑。";
    }
    private void beginUSB(Intent intent){
        int requestedPort=intent.getIntExtra("port",0);
        if(requestedPort<=1024||requestedPort>65535||displayBusy()||isDestroyed())return;
        lan.close();clearIncoming();
        if(!lease.enter()){
            home.disconnected("另一台电脑正在使用副屏，请先断开。");return;
        }
        endTrial();cancel();audio.stop();editor.reset();gestures.stop();
        retainedUsb=null;continuingUntil=0;
        setIntent(intent);
        synchronized(transportLock){
            port=requestedPort;
            currentComputer=usbId(intent);
            limit=PanelProfile.limit(intent.getIntExtra("max_fps",0));
            fallbackLimit=PanelProfile.MAX_RATE;allowedCodecs=3;decoderProblem="";
            disconnected=false;wireless=false;
            transportLock.notifyAll();
        }
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        home.waiting("正在连接 USB 副屏…");
        startVideo();
    }
    // A newly attached computer must not take over a working session.
    @Override protected void onNewIntent(Intent intent){
        super.onNewIntent(intent);
        int next=intent.getIntExtra("port",0);
        String session=intent.getStringExtra("touch_trial");
        if(session!=null){
            if(wireless)return;
            if(next==port && next>1024 && next<=65535 && session.matches("[0-9a-f]{32}")
                && trial==null && showing && width>height){
                startTrial(session,sequence,24);
            }
            return;
        }
        if(next<=1024||next>65535)return;
        retainedUsb=null;
        if(awaitingUSB(next))return;
        if(next==port&&!wireless&&usbId(intent).equals(currentComputer))return;
        if(showing||writer!=null||reserved!=null||incoming!=null||pendingUSB!=null||lan.pairing()||
            (controlsVisible()&&home.editingSettings())){
            Toast.makeText(this,"当前副屏正在使用。要切换电脑，请先返回并断开。",Toast.LENGTH_SHORT).show();
            return;
        }
        if(!hasUSBPort()&&ProjectionLease.busy(getNoBackupFilesDir())){
            Toast.makeText(this,"请先结束当前投屏。",Toast.LENGTH_SHORT).show();return;
        }
        if(confirmUSB(usbId(intent))){
            requestUSB(intent);
            return;
        }
        beginUSB(intent);
    }
    private String waitingSelection(){
        // Persist only which selected Mac may be listened for. The new endpoint
        // still verifies the paired public key and reserves its own surface.
        synchronized(transportLock){
            boolean listen=!disconnected&&pendingUSB==null&&!hasUSBPort()&&!lan.pairing()&&
                !isFinishing()&&screenUnlocked();
            return listen?lan.selectedId():"";
        }
    }
    @Override protected void onSaveInstanceState(Bundle state){
        super.onSaveInstanceState(state);
        state.putString(WAIT_FOR,waitingSelection());
    }
    @Override public Object onRetainNonConfigurationInstance(){
        // A USB endpoint is a process-local, short lived continuation only.
        // Never serialize it, extend its deadline over consecutive relaunches,
        // or let a previously approved different computer bypass confirmation.
        long now=SystemClock.elapsedRealtime();
        if(!isChangingConfigurations()||isFinishing()||now>=transitionUntil||
                !screenUnlocked()||pendingUSB!=null||lan.pairing())return "";
        if(retainedUsb!=null)return now<retainedUsb.until?retainedUsb:"";
        synchronized(transportLock){
            if(disconnected||wireless||!hasUSBPort()||confirmUSB(currentComputer))return waitingSelection();
            long deadline=continuingUntil==0?transitionUntil:Math.min(continuingUntil,transitionUntil);
            return now<deadline?new UsbContinuation(port,limit,currentComputer,lan.selectedId(),deadline):"";
        }
    }
    private void resumeLinks(){
        if(!foreground||isDestroyed()||isFinishing()||!screenUnlocked())return;
        mayOpenUsb=true;
        UsbContinuation cable=retainedUsb;
        if(cable!=null){
            if(!hasWindowFocus())return;
            retainedUsb=null;
            if(SystemClock.elapsedRealtime()>=cable.until||!cable.selected.equals(lan.selectedId())||
                    confirmUSB(cable.computer)||pendingUSB!=null||lan.pairing()||displayBusy()){
                home.disconnected("USB 连接已过期，请在 Mac 上重新连接。");
                return;
            }
            Intent next=new Intent(this,DisplayActivity.class).putExtra("port",cable.port)
                .putExtra("max_fps",cable.limit).putExtra("computer_id",cable.computer);
            beginUSB(next);
            if(!wireless&&port==cable.port)continuingUntil=cable.until;
        }
        wakeVideo();
        if((wireless||!hasUSBPort())&&lan.paired())ui.post(this::waitForMac);
    }
    @Override public void onCreate(Bundle b) {
        super.onCreate(b);
        lease=new ProjectionLease(getNoBackupFilesDir());
        audio=new PadAudio(this);
        lan=new LanEndpoint(this);
        try{
            IntentFilter filter=new IntentFilter(Intent.ACTION_SCREEN_OFF);
            filter.addAction(Intent.ACTION_SCREEN_ON);
            filter.addAction(Intent.ACTION_USER_PRESENT);
            if(android.os.Build.VERSION.SDK_INT>=33)registerReceiver(screenState,filter,Context.RECEIVER_NOT_EXPORTED);
            else registerReceiver(screenState,filter);
            screenRegistered=true;
        }catch(RuntimeException ignored){} // Power and keyguard checks remain available.
        Object retained=getLastNonConfigurationInstance();
        if(b!=null||retained!=null||(getIntent().getFlags()&Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)!=0||
                getIntent().hasExtra("touch_trial")){
            setIntent(new Intent(this,DisplayActivity.class));
            String selected=retained instanceof String?(String)retained:b==null?"":b.getString(WAIT_FOR,"");
            disconnected=selected==null||selected.isEmpty()||!selected.equals(lan.selectedId());
            if(retained instanceof UsbContinuation&&screenUnlocked()){
                retainedUsb=(UsbContinuation)retained;
                disconnected=true;
            }
            wireless=!disconnected;
        }
        port=getIntent().getIntExtra("port",0);
        currentComputer=usbId(getIntent());
        Intent approval=hasUSBPort()&&confirmUSB(currentComputer)?getIntent():null;
        if(approval!=null){port=0;currentComputer="";}
        boolean unavailable=hasUSBPort()&&!lease.enter();
        if(unavailable)port=0;
        limit=PanelProfile.limit(getIntent().getIntExtra("max_fps",0));
        preferences=getSharedPreferences("tablet_ui",MODE_PRIVATE);
        touchEnabled=preferences.getBoolean("touch",true);
        rippleEnabled=preferences.getBoolean("ripple",true);
        highRefresh=preferences.getBoolean("high",true);
        Window window=getWindow();
        window.setDecorFitsSystemWindows(false);
        if(port>1024&&port<=65535)window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        WindowManager.LayoutParams params=window.getAttributes();
        params.layoutInDisplayCutoutMode=WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
        android.view.Display screen=DisplayCaps.current(this);
        panel=DisplayCaps.panel(screen);
        if(screen!=null&&screen.getRefreshRate()>0)period=Math.round(1e9/screen.getRefreshRate());
        window.setAttributes(params);
        FrameLayout content=new FrameLayout(this);
        content.setBackgroundColor(Color.rgb(12,21,32));
        canvas=new SurfaceView(this);
        content.addView(canvas,new FrameLayout.LayoutParams(-1,-1,Gravity.CENTER));
        feedback=new Response();
        feedback.setClickable(false);
        content.addView(feedback,new FrameLayout.LayoutParams(-1,-1));
        menuLens=new MenuLens(this);
        content.addView(menuLens,new FrameLayout.LayoutParams(-1,-1));
        home=new TabletHome(this,this::action);
        content.addView(home,new FrameLayout.LayoutParams(-1,-1));
        updateHome();
        if(hasUSBPort())home.waiting("正在连接 USB 副屏…");
        if(unavailable)home.disconnected("另一台电脑正在投屏，请先断开当前连接。");
        if(approval!=null)requestUSB(approval);
        content.setMotionEventSplittingEnabled(false);
        editor=new PadEditor(this,content);
        gestures=new GestureInput(this,content);
        setContentView(content);
        canvas.getHolder().addCallback(this);
        canvas.setOnTouchListener((v,e)->{
            if(!touchReady()||!showing)return true;
            if(e.getToolType(0)==MotionEvent.TOOL_TYPE_FINGER){
                int action=e.getActionMasked();
                FrameTelemetry counter=telemetry;
                if(counter!=null&&(action==MotionEvent.ACTION_DOWN||action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL))
                    counter.touch(action==MotionEvent.ACTION_DOWN,e.getEventTime()*1_000_000L);
            }
            NativeTouch before=trial;
            int board=editor.reserved(e);
            boolean consumed=board!=0 || touch(e);
            editor.contact(e,before==trial && (trial==null||trial.editorAllowed()),board);
            return consumed;
        });
    }
    @Override public void onResume(){
        super.onResume();
        LanScreenLock notice=lockNotice;
        if(notice!=null)notice.resumed();
        foreground=true;
        if(pendingUSB!=null&&SystemClock.elapsedRealtime()>=approvalUntil)expireUSBRequest();
        ui.removeCallbacks(backgroundClose);
        viewer=new java.lang.ref.WeakReference<>(this);
        audio.resume();lan.resume();editor.usb.resume();
        resumeLinks();
        if(alive)startSampling();
        WindowInsetsController c=getWindow().getInsetsController();
        if(c!=null){
            c.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
            c.hide(WindowInsets.Type.systemBars());
        }
    }
    @Override public boolean dispatchTouchEvent(MotionEvent event){
        // A mouse button can go straight to the Android editor without a
        // preceding hover. Never let such a click submit a pending draft.
        if(editor!=null && event.getActionMasked()==MotionEvent.ACTION_DOWN &&
           (event.isFromSource(InputDevice.SOURCE_MOUSE) ||
            event.isFromSource(InputDevice.SOURCE_TOUCHPAD) ||
            event.getToolType(0)==MotionEvent.TOOL_TYPE_MOUSE)){
            boolean wasEditing=editor.visible();
            editor.mouse();
            if(wasEditing)return true;
        }
        return super.dispatchTouchEvent(event);
    }
    @Override public boolean dispatchGenericMotionEvent(MotionEvent event){
        if(editor!=null && (event.isFromSource(InputDevice.SOURCE_MOUSE) ||
           event.isFromSource(InputDevice.SOURCE_TOUCHPAD)))editor.mouse();
        return super.dispatchGenericMotionEvent(event);
    }
    @Override public void onBackPressed(){
        if(editor!=null&&editor.visible()){editor.close(true);return;}
        if(gestures!=null&&gestures.deck.open()&&gestures.back())return;
        if(lan.pairing()){lan.cancelPair();home.pairingEnded();return;}
        if(controlsVisible()&&home.back())return;
        if(showing){showControls();return;}
        super.onBackPressed();
    }
    void endTrial(){if(trial!=null)trial.stop(NativeTouch.STALE);}
    @Override public void onRequestPermissionsResult(int request,String[] perms,int[] grants){
        super.onRequestPermissionsResult(request,perms,grants);
        if(request==NativeTouch.PERMISSION&&trial!=null)trial.permissionResult();
    }
    @Override public void onWindowFocusChanged(boolean focus){
        super.onWindowFocusChanged(focus);
        if(focus)resumeLinks();
        if(!focus&&gestures!=null){endTouchWindow();gestures.abort();gestures.deck.close();cancel();}
        if(!focus && trial!=null)trial.lostFocus();
    }
    private final Runnable backgroundClose=()->{
        if(!foreground&&wireless){showing=false;close();}
    };
    @Override public void onPause(){
        mayOpenUsb=false;
        transitionUntil=foreground&&screenUnlocked()?SystemClock.elapsedRealtime()+REBUILD_MS:0;
        pauseVideo(false);endTouchWindow();
        if(trial!=null)trial.pause();
        ui.removeCallbacks(samplePanel);panelEpoch=0;
        editor.close(true);editor.usb.pause();
        if(wireless)gestures.stop();
        else{gestures.abort();gestures.deck.close();gestures.deck.clearHint();}
        foreground=false;audio.pause();lan.pause();clearIncoming();cancel();
        if(wireless){
            if(screenLocked())backgroundClose.run();
            else ui.postDelayed(backgroundClose,250);
        }
        super.onPause();
    }
    @Override public void onStop(){
        if(!isChangingConfigurations()){transitionUntil=0;retainedUsb=null;}
        if(pendingUSB!=null&&!isChangingConfigurations())rejectUSB("已离开副屏，本次 USB 请求已取消。");
        super.onStop();
    }
    @Override public void onDestroy(){
        clearUSBRequest();
        if(screenRegistered)unregisterReceiver(screenState);
        ui.removeCallbacks(samplePanel);ui.removeCallbacks(backgroundClose);
        editor.reset();editor.usb.pause();
        foreground=false;endTrial();cancel();alive=false;showing=false;audio.destroy();
        lan.destroy();clearIncoming();
        close();wakeVideo();ping.shutdownNow();lease.close();
        if(viewer.get()==this)viewer.clear();
        super.onDestroy();
    }
    @Override public void surfaceCreated(SurfaceHolder h) {
        surface=h.getSurface();
        wakeVideo();
    }
    @Override public void surfaceChanged(SurfaceHolder h,int fmt,int w,int ht){
        panel=DisplayCaps.panel(DisplayCaps.current(this));
        width=w;height=ht;
        if(w<320||ht<320||panel==null){
            endTrial();cancel();close();home.disconnected("显示区域太小，请切换到全屏。");return;
        }
        if(!showing&&!home.managing())updateHome();
        wakeVideo();
        if(alive && (w!=sentWidth||ht!=sentHeight)){
            if(wireless)gestures.stop();
            endTrial();cancel();close();
        }
        if(!hasUSBPort() && lan.paired())wireless=true;
        if(pendingUSB==null)startVideo();
        if(wireless && foreground && !showing && lan.paired())ui.post(this::waitForMac);
        sentWidth=w;sentHeight=ht;
    }
    @Override public void surfaceDestroyed(SurfaceHolder h){
        pauseVideo(false);
        gestures.stop();editor.reset();endTrial();cancel();surface=null;showing=false;audio.stop();clearIncoming();close();
        lan.refreshResume();
    }
    void close(){
        Socket current=socket;
        if(!ending(current))endSocket(current);
    }
    static ByteBuffer message(int type,int count){return ByteBuffer.allocate(count+5).put((byte)type).putInt(count);}
    boolean offerControl(byte[] data,int epoch){
        DataOutputStream target=writer;
        return epoch==sequence && wireless && foreground && showing && target!=null &&
            out.offer(new Outbound(target,data));
    }
    void offer(byte[] data){
        DataOutputStream target=writer;
        if(target==null)return;
        if(!new Outbound(target,data).submit(out)&&target==writer){
            // Never leave a stuck mouse button. Log no input payload or coordinates.
            Log.i(TAG,"disconnected phase=TX_OVERFLOW queued="+out.size()+" wireless="+wireless);
            close();
        }
    }
    void sendLoop(){
        while(alive)try{
            Outbound data=out.poll(400,TimeUnit.MILLISECONDS);
            if(data==null)continue;
            synchronized(outputLock) {
                if(data.target!=writer || ending(socket))continue;
                try{data.target.write(data.bytes);data.target.flush();}
                catch(IOException ex){
                    if(data.target==writer){
                        Log.i(TAG,"disconnected phase=TX_WRITE error="+ex.getClass().getSimpleName());
                        close();
                    }
                }
            }
        }catch(InterruptedException e){return;}
    }
    void cancel(){
        if(handDown)offer(contact(3,1,0,0,SystemClock.uptimeMillis()).array());
        handDown=false;
        if(feedback!=null)feedback.clear();
    }
    static ByteBuffer contact(int action,int count,int x,int y,long t){
        return message(3,7).put((byte)action).put((byte)(t&255)).put((byte)count).putShort((short)x).putShort((short)y);
    }
    static int norm(float v,int dim){return Math.max(0,Math.min(65535,Math.round(v*65535f/dim)));}
    boolean touch(MotionEvent e){
        if(!foreground||!showing||writer==null)return true;
        touchedUntil=System.nanoTime()+900*RenderClock.MS;
        if(gestures.touch(e,false))return true;
        if(trial!=null&&trial.touch(e))return true;
        final int masked=e.getActionMasked();
        if(masked==MotionEvent.ACTION_CANCEL){cancel();return true;}
        if(masked==MotionEvent.ACTION_DOWN){
            handDown=true;
            canvas.requestUnbufferedDispatch(e);
        }
        if(!handDown)return true;
        int action=masked==MotionEvent.ACTION_DOWN?0:masked==MotionEvent.ACTION_UP?2:1;
        int lifting=masked==MotionEvent.ACTION_POINTER_UP?e.getActionIndex():-1;
        int n=0,i0=-1,i1=-1;float x=0,y=0;
        for(int i=0;i<e.getPointerCount();i++)if(i!=lifting){
            x+=e.getX(i);y+=e.getY(i);
            if(n==0)i0=i;if(n==1)i1=i;n++;
        }
        if(n<1||n>10){cancel();return true;}
        x/=n;y/=n;
        ByteBuffer base=contact(action,n,norm(x,canvas.getWidth()),norm(y,canvas.getHeight()),e.getEventTime());
        if(n==2) {
            if(e.getPointerId(i1)<e.getPointerId(i0)){int a=i0;i0=i1;i1=a;}
            int dx=Math.round(e.getX(i1)-e.getX(i0));
            int dy=Math.round(e.getY(i1)-e.getY(i0));
            // Same bounded transport envelope. Send distance and angle information
            // adjacent to the corresponding midpoint; do not capture other apps.
            ByteBuffer detail=contact(4,2,32768+dx,32768+dy,e.getEventTime());
            offer(ByteBuffer.allocate(24).put(detail.array()).put(base.array()).array());
        }else offer(base.array());
        if(action==0)feedback.start(x,y);
        if(n>1||action==2)feedback.clear();
        if(action==2)handDown=false;
        return true;
    }
    // Local contact ripple arrives on the very next tablet vsync.
    final class Response extends View {
        private float x,y;
        private long down;
        private final Paint brush=new Paint(Paint.ANTI_ALIAS_FLAG);
        Response(){super(DisplayActivity.this);setWillNotDraw(false);brush.setStyle(Paint.Style.STROKE);}
        void start(float px,float py){
            if(!rippleEnabled)return;
            x=px;y=py;down=SystemClock.uptimeMillis();postInvalidateOnAnimation();
        }
        void clear(){if(down!=0){down=0;invalidate();}}
        @Override protected void onDraw(Canvas c) {
            if(down==0)return;
            float t=Math.min(1f,(SystemClock.uptimeMillis()-down)/185f);
            if(t>=1f){down=0;return;}
            float scale=getResources().getDisplayMetrics().density/2f;
            float r=(24+26*t)*scale;
            brush.setStrokeWidth(6*scale);brush.setColor(Color.argb((int)(72*(1-t)),0,0,0));c.drawCircle(x,y,r,brush);
            brush.setStrokeWidth(3*scale);brush.setColor(Color.argb((int)(190*(1-t)),235,249,255));c.drawCircle(x,y,r,brush);
            postInvalidateOnAnimation();
        }
    }
    // Avoid waiting for the next Wi-Fi power-save interval after a quiet
    // desktop. A lock never outlives its own foreground stream. It does not
    // keep the CPU or screen awake in the background.
    private WifiManager.WifiLock requestInteractiveWifi(){
        try{
            WifiManager wifi=getApplicationContext().getSystemService(WifiManager.class);
            if(wifi==null)return null;
            WifiManager.WifiLock mode=wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY,"padside:display");
            mode.setReferenceCounted(false);
            mode.acquire();
            Log.i(TAG,"Foreground Wi-Fi latency request acquired");
            return mode;
        }catch(RuntimeException unavailable){
            Log.i(TAG,"Using default Wi-Fi scheduling");
            return null;
        }
    }
    private void releaseInteractiveWifi(WifiManager.WifiLock mode){
        if(mode==null)return;
        try{
            if(mode.isHeld())mode.release();
            Log.i(TAG,"Foreground Wi-Fi latency request released");
        }catch(RuntimeException ignored){}
    }
    // Called under transportLock for an explicit empty BYE only. An EOF or
    // stalled decoder still uses bounded retry. Never free a reserved Wi-Fi handoff.
    private boolean finishUSB(Socket link){
        if(link!=socket||wireless||disconnected||!hasUSBPort())return false;
        port=0;currentComputer="";wireless=true;
        if(reserved==null&&incoming==null)lease.close();
        return true;
    }
    void receive(){
        android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_DISPLAY);
        int fails=0,previousPort=-1;
        VideoCapabilities capabilities=new VideoCapabilities();
        while(alive){
            MediaCodec decoder=null;
            final Socket next;
            final boolean lanStream, fast;
            synchronized(transportLock){
                try{
                    while(alive && (surface==null||!surface.isValid()||width<320||height<320||
                            (wireless&&incoming==null)||(!wireless&&(!hasUSBPort()||!mayOpenUsb))))transportLock.wait();
                }catch(InterruptedException stopped){Thread.currentThread().interrupt();return;}
                if(!alive)return;
                lanStream=wireless;
                if(port!=previousPort||lanStream){fails=0;previousPort=lanStream?-1:port;}
                fast=lanStream && fastWifi;
                if(lanStream){next=incoming;incoming=null;}
                else next=new Socket();
                if(next!=null)socket=next;
            }
            WifiManager.WifiLock wifiMode=null;
            final Socket link=next;
            String phase="CONNECT";
            int kind=-1,submitted=0;
            boolean hostEnded=false;
            try{
                final AtomicBoolean frameAck=new AtomicBoolean();
                final LanFlow feedback=new LanFlow();
                boolean receipts=false;
                int receivedFrames=0;
                link.setTcpNoDelay(true);
                link.setReceiveBufferSize(1024*1024);
                if(!lanStream)link.connect(new InetSocketAddress(InetAddress.getByName("127.0.0.1"),port),1200);
                else if(!foreground || !fullPanel())throw new IOException("No active tablet");
                else wifiMode=requestInteractiveWifi();
                link.setSoTimeout(lanStream?6800:4200);
                DataInputStream input=new DataInputStream(new BufferedInputStream(link.getInputStream(),131072));
                phase="NEGOTIATE";
                int maximum=PanelProfile.streamLimit(lanStream,fast,limit,highRefresh,fallbackLimit);
                PanelProfile physical=panel;
                PanelProfile profile=physical==null?null:capabilities.negotiate(physical,width,height,maximum,allowedCodecs);
                if(profile==null){
                    decoderProblem="这台平板无法解码当前显示模式，请降低分辨率后重试。";
                    throw new IOException("codec unsupported");
                }
                phase="HELLO";
                streaming=profile;
                ui.post(()->{
                    if(link!=socket||!alive||!foreground||streaming!=profile)return;
                    period=Math.round(1e9/profile.fps);
                    DisplayCaps.request(getWindow(),DisplayCaps.current(this),surface,profile.fps);
                });
                synchronized(outputLock) {
                    out.clear();
                    DataOutputStream w=new DataOutputStream(link.getOutputStream());
                    w.write(profile.hello(lanStream));
                    w.flush();
                    writer=w;
                }
                long began=SystemClock.elapsedRealtime();int frames=0;
                byte[] body=new byte[1024*1024];
                while(alive) {
                    phase="RX_HEADER";
                    kind=input.readUnsignedByte();
                    int len=input.readInt();
                    phase="RX_SIZE";
                    if(len<0||len>16*1024*1024)throw new IOException("Invalid length");
                    if(len>body.length)body=new byte[len];
                    phase="RX_BODY";
                    input.readFully(body,0,len);
                    if(lanStream!=wireless)break;
                    if(ending(link))continue;
                    phase="DISPATCH";
                    ByteBuffer b=ByteBuffer.wrap(body,0,len);
                    if(kind==0x81 && len>6){
                        phase="CONFIG";
                        int codec=b.get()&255,w=b.getShort()&65535,h=b.getShort()&65535;
                        if((codec!=PanelProfile.HEVC&&codec!=PanelProfile.AVC)||
                            (profile.codecs&codec)==0||w!=profile.width||h!=profile.height||len>65536)
                            throw new IOException("Size or codec");
                        final int epoch;
                        synchronized(outputLock){
                            synchronized(transportLock){
                                epoch=++sequence;
                                renderedEpoch=-1;
                                showing=false;
                            }
                        }
                        if(lanStream)ui.post(()->{if(link==socket&&epoch==sequence)gestures.stop();});
                        audio.stop();
                        if(decoder!=null){release(decoder);decoder=null;}
                        phase="SURFACE";
                        Surface s=surface;
                        if(s==null||!s.isValid())throw new IOException("surface lost");
                        final AtomicBoolean once=new AtomicBoolean();
                        final LanVideoWatch health=lanStream?new LanVideoWatch():null;
                        final FrameTelemetry counter=new FrameTelemetry();
                        telemetry=counter;
                        watch=health;
                        try{
                            phase="DECODER_OPEN";
                            decoder=capabilities.open(profile,codec,Arrays.copyOfRange(body,5,len),s);
                            phase="DECODER_START";
                            submitted=0;
                            decoder.setOnFrameRenderedListener((rendered,pts,nanos)->{
                                if(link!=socket||epoch!=sequence||counter!=telemetry||!alive||ending(link))return;
                                if(health!=null)health.presented(pts,SystemClock.elapsedRealtime());
                                FrameTelemetry.Window sample=counter.rendered(pts,nanos);
                                if(sample!=null&&foreground&&showing)presented(sample,profile,link,epoch);
                                if(once.compareAndSet(false,true))firstFrame(link,epoch,lanStream,s,frameAck);
                            },ui);
                            decoder.start();
                        }catch(IOException|RuntimeException unavailable){
                            if(s.isValid()&&s==surface&&link==socket&&epoch==sequence){
                                if((profile.codecs&~codec)!=0) allowedCodecs=profile.codecs&~codec;
                                else if(profile.fps>60){fallbackLimit=60;allowedCodecs=3;}
                                else if(profile.fps>30){fallbackLimit=30;allowedCodecs=3;}
                                else decoderProblem="视频解码未能启动。可尝试更低的显示模式。";
                            }
                            throw unavailable;
                        }
                        Log.i(TAG,"CONFIG "+(codec==PanelProfile.HEVC?"HEVC ":"AVC ")+w+"x"+h+
                                " "+decoder.getName()+" requested "+profile.fps+" fps");
                        final MediaCodec dest=decoder;
                        new Thread(()->drain(dest,link,epoch,lanStream,fast,counter),"MorkSidePad render").start();
                    } else if(kind==0x82 && len>9 && decoder!=null) {
                        // Cumulative receive credits are independent of the
                        // first-render ACK. Never block the decoder on them.
                        if(receipts && link==socket && wireless)
                            offerControl(LanAudio.videoReceipt(++receivedFrames),sequence);
                        boolean key=(b.get()&1)!=0;long pts=b.getLong();
                        // High refresh uses capture intervals, not arrival spacing.
                        if(lanStream&&!fast)pts=System.nanoTime()/1000L;
                        phase="WAIT_INPUT";
                        // Some codecs allocate the output pool only after the first keyframe.
                        // Allow startup to finish, but cancel quickly if the surface or link goes away.
                        int index=-1;
                        long deadline=SystemClock.elapsedRealtime()+(showing?300:1200);
                        do {
                            index=decoder.dequeueInputBuffer(50000);
                        } while(index<0 && alive && link==socket && !link.isClosed() &&
                                SystemClock.elapsedRealtime()<deadline);
                        if(index<0){
                            if(profile.fps>60&&link==socket&&!link.isClosed())fallbackLimit=60;
                            throw new IOException("No decoder buffer");
                        }
                        phase="INPUT_SIZE";
                        ByteBuffer buffer=decoder.getInputBuffer(index);
                        if(buffer==null||buffer.capacity()<len-9)throw new IOException("Oversized frame");
                        buffer.clear();buffer.put(body,9,len-9);
                        phase="QUEUE_INPUT";
                        decoder.queueInputBuffer(index,0,len-9,pts,key?MediaCodec.BUFFER_FLAG_KEY_FRAME:0);
                        ++submitted;
                        LanVideoWatch health=watch;
                        if(health!=null)health.queued(pts,SystemClock.elapsedRealtime());
                        ++frames;
                        if(frames>10&&showing)fails=0;
                        long now=SystemClock.elapsedRealtime();
                        if(now-began>=5000){
                            Log.i(TAG,"received "+Math.round(frames*10000.0/(now-began))/10.0+" fps");
                            began=now;frames=0;
                        }
                    }else if(lanStream&&kind==0x85&&len==8&&b.getLong(0)==0x5053555342303031L){
                        // PSUSB001 is meaningful only after acknowledging a rendered TLS stream.
                        if(link==socket&&wireless&&frameAck.get())lan.allowWiredReturn(link,sequence);
                    }else if(LanScreenLock.wakeAdvertised(lanStream,link,kind,b)){
                        if(lockNotice==null && link==socket && wireless && frameAck.get())
                            lockNotice=new LanScreenLock(link,writer,outputLock,ui::postDelayed,
                                ()->endSocket(link),lan.lockSent());
                    }else if(LanScreenLock.advertised(lanStream,link,kind,b)){
                        if(lockNotice==null && link==socket && wireless)
                            lockNotice=new LanScreenLock(link,writer,outputLock,ui::postDelayed,()->endSocket(link));
                    }else if(kind==0x85&&len==8&&b.getInt(0)==0x50534731){
                        final int epoch=sequence,allowed=b.getShort(4)&65535,result=body[6]&255,item=body[7]&255;
                        ui.post(()->{if(link==socket&&epoch==sequence)gestures.notice(epoch,allowed,result,item);});
                    }else if(kind==0x85&&len==8&&b.getInt(0)==0x50533547){
                        final int epoch=sequence;
                        if(lanStream&&link==socket&&frameAck.get()){
                            final int version=body[4]&255,mode=body[5]&255,result=body[6]&255,item=body[7]&255;
                            ui.post(()->{if(link==socket&&epoch==sequence)gestures.fiveNotice(epoch,version,mode,result,item);});
                        }
                    }else if(lanStream&&kind==0x85&&len==8&&Arrays.equals(PadEditor.CAPABILITY,Arrays.copyOf(body,8))){
                        final int epoch=sequence;
                        ui.post(()->{if(link==socket&&epoch==sequence&&wireless)editor.enable(epoch);});
                    }else if(lanStream&&kind==0x85&&len==8&&link==socket&&wireless&&
                              Arrays.equals(LanAudio.VIDEO_CREDIT,Arrays.copyOf(body,8))){
                        if(!receipts && wirelessRendered(sequence))
                            receipts=offerControl(LanAudio.videoReceipt(0),sequence);
                    }else if(lanStream&&kind==0x85&&len==8&&link==socket&&wireless&&
                              Arrays.equals(LanAudio.CAPABILITY,Arrays.copyOf(body,8))){
                        audio.enableWireless(sequence);
                    }else if(lanStream&&kind>=LanAudio.OPEN&&kind<=LanAudio.STOP&&link==socket&&wireless){
                        audio.packet(sequence,kind,b);
                    }else if(lanStream&&kind==0x85&&len==8&&link==socket&&wireless){
                        long now=SystemClock.elapsedRealtimeNanos()/1000;
                        if(feedback.observe(b.getLong(),now)){
                            if(feedback.refreshDue(now))feedback.sample(lan.frequency(),now);
                            int report=feedback.pending();
                            if(report>=0&&link==socket&&offerControl(message(10,2)
                                .putShort((short)report).array(),sequence))feedback.sent();
                        }
                    }else if(lanStream&&kind==0x87&&len==5){
                        final int epoch=sequence,id=b.getInt(),code=b.get()&255;
                        ui.post(()->{if(link==socket&&epoch==sequence&&wireless)editor.reply(epoch,id,code);});
                    }else if(kind==0x86&&len==0){
                        hostEnded=true;
                        Log.i(TAG,"disconnected phase=GOODBYE frames="+submitted);
                        break;
                    }else if(kind!=0x85){
                        phase="PACKET_TYPE";
                        throw new IOException("stream ended");
                    }
                }
            }catch(Exception ex){
                if(alive)Log.i(TAG,"disconnected phase="+phase+" type="+kind+" frames="+submitted+
                    " error="+ex.getClass().getSimpleName());
            }
            finally {
                LanScreenLock notice=lockNotice;
                if(notice!=null)notice.readerEnded();else endSocket(link);
                watch=null;
                telemetry=null;streaming=null;
                releaseInteractiveWifi(wifiMode);
                final boolean usbEnded;
                synchronized(outputLock){
                    synchronized(transportLock){
                        showing=false;
                        renderedEpoch=-1;
                        sequence++;
                        usbEnded=!lanStream&&hostEnded&&finishUSB(link);
                        if(socket==next)socket=null;
                        if(lanStream && wireless && reserved==null && incoming==null)lease.close();
                    }
                    writer=null;lockNotice=null;out.clear();
                }
                audio.stop();
                final int ended=sequence;
                ui.post(()->{
                    if(sequence==ended){
                        gestures.stop();editor.reset();
                        if(lanStream&&wireless)lan.streamEnded();
                        if(!showing&&!disconnected&&!isDestroyed()&&incoming==null){
                            if(usbEnded&&wireless&&!hasUSBPort()&&reserved==null){
                                setIntent(new Intent(this,DisplayActivity.class));
                                getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                                DisplayCaps.clear(getWindow(),surface);
                                updateHome();home.disconnected("USB 副屏已结束。");
                                waitForMac();
                            }else if(!decoderProblem.isEmpty())disconnect(decoderProblem);
                            else if(lanStream&&wireless){
                                DisplayCaps.clear(getWindow(),surface);
                                updateHome();home.disconnected("无线副屏已断开。");
                            }
                            else if(!lanStream&&!wireless)home.waiting("正在重新连接 USB 副屏…");
                        }
                    }
                    if(trial!=null&&!trial.current())endTrial();
                });
                if(decoder!=null)release(decoder);
            }
            if(alive && wireless) {
                if(lanStream)ui.post(()->{
                    if(foreground && !showing && wireless){
                        cancel();
                        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                        waitForMac();
                    }
                });
            }else if(alive&&!lanStream){
                if(++fails>=5){
                    final int ended=sequence;
                    ui.post(()->{if(sequence==ended&&!showing&&!wireless&&!isDestroyed())
                        disconnect("未能连接 USB 副屏。请检查数据线与 Mac 的连接状态。");});
                }
                SystemClock.sleep(fails>=5?1200:450);
            }
        }
    }
    // MediaCodec reports a displayed frame on the UI handler. A decoder that
    // has been replaced must not hide the waiting UI or acknowledge another link.
    private void firstFrame(Socket link,int epoch,boolean lanStream,Surface target,AtomicBoolean ack){
        synchronized(transportLock){
            if(!alive || link!=socket || link.isClosed() || epoch!=sequence || surface!=target ||
               !target.isValid() || wireless!=lanStream || (lanStream && !foreground) || ending(link))return;
            renderedEpoch=epoch;
            if(!lanStream)continuingUntil=0;
            showing=true;
            overloaded=0;renderedFps=0;measuredAt=0;
            home.connected();
        }
        Log.i(TAG,"First frame rendered; multi-contact enabled");
        if(!lanStream)return;
        if(ack.get()){gestures.rendered(epoch);return;}
        try{
            ping.execute(()->{
                try{
                    synchronized(outputLock){
                        DataOutputStream stream=writer;
                        if(link!=socket || epoch!=sequence || !alive || !showing || !foreground ||
                           !wireless || stream==null || link.isClosed() || !ack.compareAndSet(false,true))return;
                        stream.write(message(0x06,0).array());
                        stream.flush();
                    }
                }catch(IOException|RuntimeException failed){endSocket(link);}
            });
        }catch(RejectedExecutionException stopped){endSocket(link);}
    }
    private void presented(FrameTelemetry.Window sample,PanelProfile profile,Socket link,int epoch){
        renderedFps=sample.fps();measuredAt=SystemClock.elapsedRealtime();
        DataOutputStream target=writer;
        if(target!=null && epoch==sequence && link==socket && out.size()<16)
            out.offer(new Outbound(target,sample.packet()));
        // Before Android 14 the framework may drop notifications for a frame
        // that did render. Do not use gaps there to downgrade the next session.
        if(android.os.Build.VERSION.SDK_INT>=34 && sample.overloaded(profile.fps)){
            if(++overloaded>=3)fallbackLimit=60;
        }else overloaded=0;
    }
    void release(MediaCodec c){
        try{c.stop();}catch(Exception ignored){}
        try{c.release();}catch(Exception ignored){}
    }
    void drain(MediaCodec decoder,Socket link,int epoch,boolean lanStream,boolean fast,FrameTelemetry counter) {
        android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_DISPLAY);
        MediaCodec.BufferInfo info=new MediaCodec.BufferInfo();
        RenderClock clock=new RenderClock();
        long reportAt=System.nanoTime(),queued=0,ingress=0;
        int samples=0,immediate=0;
        try{
            while(alive&&epoch==sequence&&link==socket){
                int id=decoder.dequeueOutputBuffer(info,100000);
                if(id<0)continue;
                long now=System.nanoTime();
                lastFrame=now;
                int policy=pace;
                long when=!lanStream ? clock.due(info.presentationTimeUs,now,policy,touchedUntil,panelEpoch,period) :
                        fast ? clock.wirelessDue(info.presentationTimeUs,now,touchedUntil,panelEpoch,period) : now;
                counter.released(info.presentationTimeUs);
                decoder.releaseOutputBuffer(id,when);
                // Aggregate timing only. Do not record input or screen data.
                long transit=now-info.presentationTimeUs*1000L+RenderClock.REFERENCE;
                if(lanStream || (transit>=0&&transit<140*RenderClock.MS)){
                    samples++;if(!lanStream)ingress+=transit;queued+=when-now;
                    if(when==now)immediate++;
                }
                if(now-reportAt>=5000*RenderClock.MS){
                    if(samples>0)Log.i(TAG,"render mode="+pace+" count="+samples+
                        (lanStream?" wireless":" transit_est_us="+(ingress/samples/1000))+" queue_us="+(queued/samples/1000)+" immediate="+immediate+
                        " sync="+(panelEpoch!=0&&now-panelEpoch<600*RenderClock.MS)+" period_us="+period/1000);
                    samples=0;queued=0;ingress=0;immediate=0;reportAt=now;
                }
            }
        }catch(Exception ex){
            if(epoch==sequence&&link==socket){
                Log.i(TAG,"disconnected phase=RENDER error="+ex.getClass().getSimpleName());
                close();
            }
        }
    }
}
