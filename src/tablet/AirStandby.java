package local.padside.touch;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.database.ContentObserver;
import android.net.*;
import android.os.*;
import android.provider.Settings;
import android.view.Surface;
import java.io.File;

// Lives only in :airplay. This is an opt-in, visible connected-device service.
// It owns discovery until the authenticated stream moves to the secure Activity.
public final class AirStandby extends Service {
    private static final String CHANNEL="airplay_standby",STOP="local.padside.touch.STOP_STANDBY";
    private static final String OFFER="local.padside.touch.AIR_OFFER";
    private static final String WAKE="local.padside.touch.AIR_WAKE";
    private static final int NOTICE=2150;
    private static AirStandby instance;
    private static AirActivity visible;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final AirInvite invite=new AirInvite();
    private AirSession session;
    private PendingIntent pending;
    private AirWakeActivity prompt;
    private boolean woke;
    private NotificationManager notices;
    private ConnectivityManager networks;
    private boolean listening;
    private int failures;

    static SharedPreferences prefs(Context context){
        return context.getSharedPreferences("air-standby",MODE_PRIVATE);
    }
    static boolean enabled(Context context){return prefs(context).getBoolean("enabled",false);}
    static boolean dark(Context context){return prefs(context).getBoolean("dark",false);}
    static void dark(Context context,boolean on){
        on=on&&enabled(context);
        prefs(context).edit().putBoolean("dark",on).apply();
        if(!on)PadScreenAdmin.set(context,false);
        if(instance!=null)instance.reconcile();
    }
    static boolean remembers(Context context){
        return new AirClients(new File(context.getNoBackupFilesDir(),"air-display")).hasClients();
    }
    static boolean unlocked(Context context){
        PowerManager power=context.getSystemService(PowerManager.class);
        KeyguardManager guard=context.getSystemService(KeyguardManager.class);
        return power!=null&&power.isInteractive()&&guard!=null&&!guard.isKeyguardLocked()&&!guard.isDeviceLocked();
    }
    private static boolean allowed(Context context){
        NotificationManager m=context.getSystemService(NotificationManager.class);
        if(m==null||!m.areNotificationsEnabled()||context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)
             !=PackageManager.PERMISSION_GRANTED)return false;
        NotificationChannel channel=m.getNotificationChannel(CHANNEL);
        return channel==null||channel.getImportance()!=NotificationManager.IMPORTANCE_NONE;
    }
    static boolean enable(Context context){
        if(!allowed(context)||!remembers(context)||AirPairProvider.current(context)==null)return false;
        if(!prefs(context).edit().putBoolean("enabled",true).commit())return false;
        if(start(context))return true;
        disable(context);return false;
    }
    static void resumeEnabled(Context context){
        if(instance==null&&enabled(context)&&(!allowed(context)||!remembers(context)||!start(context)))disable(context);
    }
    private static boolean start(Context context){
        try{return context.startForegroundService(new Intent(context,AirStandby.class))!=null;}
        catch(RuntimeException unavailable){return false;}
    }
    static void disable(Context context){
        prefs(context).edit().putBoolean("enabled",false).putBoolean("dark",false).apply();
        PadScreenAdmin.set(context,false);
        if(instance!=null)instance.end();
        else context.stopService(new Intent(context,AirStandby.class));
    }
    public static final class Restore extends BroadcastReceiver {
        @Override public void onReceive(Context context,Intent intent){
            if(!Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())&&
               !Intent.ACTION_MY_PACKAGE_REPLACED.equals(intent.getAction()))return;
            if(enabled(context)&&allowed(context)&&remembers(context))start(context);
        }
    }
    @Override public IBinder onBind(Intent intent){return null;}
    @Override public void onCreate(){
        super.onCreate();
        notices=getSystemService(NotificationManager.class);
        networks=getSystemService(ConnectivityManager.class);
        NotificationChannel channel=new NotificationChannel(CHANNEL,"AirPlay 后台接收",NotificationManager.IMPORTANCE_LOW);
        channel.setShowBadge(false);notices.createNotificationChannel(channel);
    }
    @Override public int onStartCommand(Intent intent,int flags,int startId){
        if(intent!=null&&STOP.equals(intent.getAction())){disable(this);return START_NOT_STICKY;}
        if(!enabled(this)||!allowed(this)){disable(this);return START_NOT_STICKY;}
        if(listening){reconcile();return START_STICKY;}
        try{
            startForeground(NOTICE,notification("准备接收 AirPlay",null),ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE);
            instance=this;listening=true;
            IntentFilter filter=new IntentFilter(Intent.ACTION_SCREEN_ON);
            filter.addAction(Intent.ACTION_SCREEN_OFF);filter.addAction(Intent.ACTION_USER_PRESENT);
            if(Build.VERSION.SDK_INT>=33)registerReceiver(screen,filter,Context.RECEIVER_NOT_EXPORTED);
            else registerReceiver(screen,filter);
            networks.registerDefaultNetworkCallback(networkEvents,main);
            getContentResolver().registerContentObserver(AirPairProvider.URI,false,pairEvents);
            reconcile();
            return START_STICKY;
        }catch(RuntimeException unavailable){disable(this);return START_NOT_STICKY;}
    }
    private Notification notification(String text,PendingIntent open){
        int flags=PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT;
        if(open==null)open=PendingIntent.getActivity(this,0,new Intent(this,AirStandbySettings.class),flags);
        PendingIntent stop=PendingIntent.getService(this,1,new Intent(this,AirStandby.class).setAction(STOP),flags);
        return new Notification.Builder(this,CHANNEL).setSmallIcon(R.drawable.air_status)
            .setContentTitle("MorkSidePad · AirPlay").setContentText(text).setContentIntent(open)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setOngoing(true).setOnlyAlertOnce(true)
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(new Notification.Action.Builder(null,"关闭后台接收",stop).build()).build();
    }
    private void status(String text){
        if(listening)notices.notify(NOTICE,notification(text,pending));
    }
    private final BroadcastReceiver screen=new BroadcastReceiver(){
        @Override public void onReceive(Context c,Intent event){
            if(Intent.ACTION_SCREEN_OFF.equals(event.getAction())){
                if(invite.pending()||!dark(c)||(session!=null&&session.incoming()))drop();
                endProjection();
            }
            if(prompt!=null)prompt.checkUnlock();
            reconcile();
        }
    };
    private final ConnectivityManager.NetworkCallback networkEvents=new ConnectivityManager.NetworkCallback(){
        @Override public void onAvailable(Network n){failures=0;reconcile();}
        @Override public void onCapabilitiesChanged(Network n,NetworkCapabilities caps){reconcile();}
        @Override public void onLost(Network n){reconcile();}
    };
    private final ContentObserver pairEvents=new ContentObserver(main){
        @Override public void onChange(boolean selfChange){
            if(listening){endProjection();disable(AirStandby.this);}
        }
    };
    private boolean wifi(){
        Network n=networks.getActiveNetwork();
        NetworkCapabilities caps=n==null?null:networks.getNetworkCapabilities(n);
        return caps!=null&&caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)&&
            !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN);
    }
    private boolean available(){
        return listening&&enabled(this)&&allowed(this)&&(unlocked(this)||dark(this))&&wifi();
    }
    private final Runnable retry=this::reconcile;
    private final Runnable timeout=()->{if(session!=null)lost(session,"本次投屏等待超时");};
    private void reconcile(){
        if(!listening)return;
        if(!enabled(this)||!allowed(this)){disable(this);return;}
        if(visible!=null)return;
        if(!wifi()||(!unlocked(this)&&!dark(this))){
            drop();status(wifi()?"平板解锁后继续接收":"等待连接 Wi-Fi");return;
        }
        if(session!=null||main.hasCallbacks(retry))return;
        if(!remembers(this)){disable(this);return;}
        session=new AirSession(this);
        session.start();
    }
    void ready(AirSession sender){
        if(sender==session&&!invite.pending()){
            failures=0;status("等待已配对的 Mac 投屏");
        }
    }
    void receiving(AirSession sender){
        if(sender==session)main.postDelayed(timeout,AirInvite.WINDOW);
    }
    void offer(AirSession sender){
        if(sender!=session||visible!=null||invite.pending())return;
        byte[] mac=AirPairProvider.current(this);
        long id=SystemClock.elapsedRealtimeNanos();
        if(!available()||!sender.claimable()||!invite.begin(id,SystemClock.elapsedRealtime(),mac)){
            lost(sender,"请检查无线配对，并断开其他副屏连接");return;
        }
        boolean locked=!unlocked(this);
        Intent open=(locked?new Intent(this,AirWakeActivity.class):AirTouchLink.receiver(this,mac)).putExtra(OFFER,id)
            .setIdentifier(Long.toString(id))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS);
        pending=PendingIntent.getActivity(this,2,open,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_ONE_SHOT);
        status(locked?"已收到 Mac 投屏，解锁后点此接收":"已收到 Mac 投屏，点此显示画面");
        // A foreground service alone is not permission to open a window.
        // The notification remains usable if the system blocks this launch.
        if(Settings.canDrawOverlays(this)){
            try{
                if(locked&&dark(this)){
                    Intent wake=new Intent(open);
                    if(!getSystemService(PowerManager.class).isInteractive())wake.putExtra(WAKE,id);
                    startActivity(wake);
                }else if(unlocked(this))startActivity(open);
            }catch(RuntimeException blocked){/* User can tap the notification. */}
        }
    }
    // Only the private prompt can appear above the keyguard. It has no
    // decoder or input channel. Re-check the current offer on both sides
    // of the system unlock dialog, including expiry and pairing revocation.
    private boolean validPrompt(AirWakeActivity gate,byte[] mac){
        return dark(this)&&available()&&session!=null&&session.claimable()&&
            invite.matches(gate.getIntent().getLongExtra(OFFER,0),SystemClock.elapsedRealtime(),mac);
    }
    static boolean register(AirWakeActivity gate){
        AirStandby s=instance;
        if(s==null||s.prompt!=null||!s.validPrompt(gate,AirPairProvider.current(gate))||
           (!unlocked(gate)&&!s.session.wakeReady()))return false;
        s.woke=false;s.prompt=gate;
        return true;
    }
    static void turningOn(AirWakeActivity gate){
        AirStandby s=instance;
        if(s!=null&&s.prompt==gate){
            Intent event=gate.getIntent();
            s.woke=event.getLongExtra(WAKE,0)==event.getLongExtra(OFFER,-1);
        }
    }
    static Intent afterUnlock(AirWakeActivity gate){
        AirStandby s=instance;
        byte[] mac=AirPairProvider.current(gate);
        if(s==null||s.prompt!=gate||!unlocked(gate)||!s.validPrompt(gate,mac))return null;
        long id=gate.getIntent().getLongExtra(OFFER,0);
        Intent next=AirTouchLink.receiver(gate,mac).putExtra(OFFER,id);
        if(s.woke)next.putExtra(WAKE,id);
        s.prompt=null;
        return next;
    }
    static void dismissed(AirWakeActivity gate){
        if(instance!=null&&instance.prompt==gate){
            instance.prompt=null;instance.woke=false;
        }
    }
    static boolean foregroundPair(AirActivity page){
        return instance!=null&&visible==page&&instance.available()&&
            AirTouchLink.samePair(page.getIntent(),AirPairProvider.current(page));
    }
    void lost(AirSession sender,String reason){
        if(sender!=session)return;
        drop();
        status(reason==null?"正在恢复接收":reason);
        main.postDelayed(retry,reason==null?650:Math.min(30000L,1000L<<Math.min(5,failures++)));
    }
    private void cancelOffer(){
        invite.clear();main.removeCallbacks(timeout);
        woke=false;
        if(prompt!=null){prompt.finish();prompt=null;}
        if(pending!=null){pending.cancel();pending=null;}
    }
    private void drop(){
        main.removeCallbacks(retry);cancelOffer();
        if(session!=null){session.close();session=null;}
    }
    static boolean automatic(AirActivity page){return page.getIntent().hasExtra(OFFER);}
    static AirSession open(AirActivity page,Surface surface){
        if(visible!=null)return null;
        AirStandby service=instance;
        AirSession acquired;
        if(automatic(page)){
            if(service==null||service.session==null)return null;
            long id=page.getIntent().getLongExtra(OFFER,0);
            if(!service.invite.accept(id,SystemClock.elapsedRealtime(),AirPairProvider.current(page),
                    service.available()&&unlocked(page),service.session.claimable()))return null;
            if(service.woke&&page.getIntent().getLongExtra(WAKE,0)==id&&PadScreenAdmin.enabled(page))
                page.markWoken();
            acquired=service.session;service.session=null;service.cancelOffer();
            acquired.attach(page,surface);
        }else{
            if(service!=null)service.drop();
            acquired=new AirSession(page,surface);acquired.start();
        }
        visible=page;
        if(service!=null)service.status("正在接收 AirPlay，触控由接收页管理");
        return acquired;
    }
    static void release(AirActivity page){
        if(visible!=page)return;
        visible=null;
        if(instance!=null){
            instance.status("正在恢复接收");
            instance.main.postDelayed(instance.retry,650);
        }
    }
    private static void endProjection(){
        if(visible!=null&&automatic(visible))visible.endProjection();
    }
    private void end(){
        listening=false;
        if(instance==this)instance=null;
        drop();stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();
    }
    @Override public void onDestroy(){
        if(instance==this)instance=null;
        listening=false;drop();
        main.removeCallbacksAndMessages(null);
        try{unregisterReceiver(screen);}catch(RuntimeException ignored){}
        try{networks.unregisterNetworkCallback(networkEvents);}catch(RuntimeException ignored){}
        getContentResolver().unregisterContentObserver(pairEvents);
        super.onDestroy();
    }
}
