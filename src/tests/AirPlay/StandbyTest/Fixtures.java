package local.padside.touch;

import java.io.File;
import java.util.*;
import io.github.seancheung.airplayer.bridge.RaopCallbackHandler;

// A deterministic main queue. AirSession still runs its real serial worker.
class SystemClock {
    static long now=1000;
    static long elapsedRealtime(){return now;}
    static long elapsedRealtimeNanos(){return now*1000000;}
}
class Looper {static Looper getMainLooper(){return null;}}
class Handler {
    private static final List<Handler> all=new ArrayList<>();
    private final Map<Runnable,Long> work=new LinkedHashMap<>();
    Handler(Looper ignored){all.add(this);}
    void post(Runnable r){postDelayed(r,0);}
    synchronized void postDelayed(Runnable r,long delay){work.put(r,SystemClock.now+delay);}
    synchronized boolean hasCallbacks(Runnable r){return work.containsKey(r);}
    synchronized void removeCallbacks(Runnable r){work.remove(r);}
    synchronized void removeCallbacksAndMessages(Object token){work.clear();}
    private synchronized Runnable next(){
        for(Map.Entry<Runnable,Long> e:work.entrySet())if(e.getValue()<=SystemClock.now){
            Runnable r=e.getKey();work.remove(r);return r;
        }
        return null;
    }
    static void drain(){
        for(Handler h:new ArrayList<>(all)){
            Runnable r;
            while((r=h.next())!=null)r.run();
        }
    }
}
class Log {static void i(String tag,String s){}}
class Build {static class VERSION {static final int SDK_INT=35;}}
class Manifest {static class permission {static final String BLUETOOTH_CONNECT="nearby";}}
class PackageManager {static final int PERMISSION_GRANTED=0;}
class ServiceInfo {static final int FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE=1;}
class R {static class drawable {static final int air_status=1;}}
class IBinder {}
class Surface {}
class Settings {static boolean overlays;static boolean canDrawOverlays(Context c){return overlays;}}
class PowerManager {boolean isInteractive(){return !Context.off;}}
class KeyguardManager {
    static boolean secure=true;
    boolean isKeyguardLocked(){return Context.locked;}
    boolean isDeviceLocked(){return Context.locked;}
    boolean isDeviceSecure(){return secure;}
    static class KeyguardDismissCallback {
        public void onDismissSucceeded(){} public void onDismissCancelled(){} public void onDismissError(){}
    }
    void requestDismissKeyguard(Activity a,KeyguardDismissCallback cb){
        if(secure)cb.onDismissCancelled();
        else {Context.locked=false;cb.onDismissSucceeded();}
    }
}
class SharedPreferences {
    final Map<String,Boolean> values=new HashMap<>();
    long getLong(String k,long def){return 101L;}
    boolean getBoolean(String k,boolean def){return values.getOrDefault(k,def);}
    SharedPreferences edit(){return this;}
    SharedPreferences putBoolean(String k,boolean v){values.put(k,v);return this;}
    SharedPreferences putLong(String k,long v){return this;}
    void apply(){}
    boolean commit(){return true;}
}
class Context {
    static final int MODE_PRIVATE=0,RECEIVER_NOT_EXPORTED=1;
    static File dir;
    static boolean locked,off;
    static Intent latest;
    static final DevicePolicyManager policy=new DevicePolicyManager();
    static final SharedPreferences prefs=new SharedPreferences();
    static final ConnectivityManager net=new ConnectivityManager();
    static final NsdManager nsd=new NsdManager();
    static final ContentResolver resolver=new ContentResolver();
    static final NotificationManager notices=new NotificationManager();
    static BroadcastReceiver screenListener;
    static int launches,serviceStarts;
    static boolean nearby=true,notifications=true;
    Context getApplicationContext(){return this;}
    SharedPreferences getSharedPreferences(String k,int mode){return prefs;}
    File getNoBackupFilesDir(){return dir;}
    <T>T getSystemService(Class<T> type){
        return type.cast(type==ConnectivityManager.class?net:type==NsdManager.class?nsd:
            type==NotificationManager.class?notices:type==DevicePolicyManager.class?policy:
            type==PowerManager.class?new PowerManager():new KeyguardManager());
    }
    int checkSelfPermission(String name){return nearby?0:-1;}
    ContentResolver getContentResolver(){return resolver;}
    void registerReceiver(BroadcastReceiver r,IntentFilter f,int... flags){screenListener=r;}
    void unregisterReceiver(BroadcastReceiver r){screenListener=null;}
    Object startForegroundService(Intent i){serviceStarts++;return this;}
    void stopService(Intent i){}
    void startActivity(Intent i){launches++;latest=i;}
}
abstract class Service extends Context {
    static final int START_STICKY=1,START_NOT_STICKY=2,STOP_FOREGROUND_REMOVE=1;
    public abstract IBinder onBind(Intent i);
    public abstract int onStartCommand(Intent i,int flags,int id);
    public void onCreate(){} public void onDestroy(){}
    void startForeground(int id,Notification n,int type){notices.notify(id,n);}
    void stopForeground(int flags){} void stopSelf(){}
}
abstract class BroadcastReceiver {public abstract void onReceive(Context c,Intent i);}
abstract class ContentObserver {ContentObserver(Handler h){} public abstract void onChange(boolean self);}
class ContentResolver {
    ContentObserver observer;
    void registerContentObserver(Object uri,boolean b,ContentObserver o){observer=o;}
    void unregisterContentObserver(ContentObserver o){observer=null;}
}
class IntentFilter {IntentFilter(String s){} void addAction(String action){}}
class Intent {
    static final String ACTION_BOOT_COMPLETED="boot",ACTION_MY_PACKAGE_REPLACED="updated",ACTION_SCREEN_ON="screen",
         ACTION_SCREEN_OFF="lock",ACTION_USER_PRESENT="unlock";
    static final int FLAG_ACTIVITY_NEW_TASK=1,FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS=2;
    private String action;private final Map<String,Long> extras=new HashMap<>();
    final Class<?> target;byte[] pair;
    Intent(Context c,Class<?> target){this.target=target;}
    Intent(Intent other){target=other.target;extras.putAll(other.extras);pair=other.pair;}
    Intent setAction(String s){action=s;return this;} String getAction(){return action;}
    Intent setIdentifier(String id){return this;} Intent addFlags(int n){return this;}
    Intent putExtra(String key,long v){extras.put(key,v);return this;}
    boolean hasExtra(String key){return extras.containsKey(key);}
    long getLongExtra(String key,long def){return extras.getOrDefault(key,def);}
}
class PendingIntent {
    static final int FLAG_IMMUTABLE=1,FLAG_UPDATE_CURRENT=2,FLAG_ONE_SHOT=4;
    final Intent open;boolean cancelled;
    PendingIntent(Intent intent){open=intent;}
    static PendingIntent getActivity(Context c,int n,Intent i,int flags){return new PendingIntent(i);}
    static PendingIntent getService(Context c,int n,Intent i,int flags){return new PendingIntent(i);}
    void cancel(){cancelled=true;}
}
class NotificationManager {
    static final int IMPORTANCE_LOW=1,IMPORTANCE_NONE=0;
    Notification current;
    boolean areNotificationsEnabled(){return Context.notifications;}
    NotificationChannel getNotificationChannel(String id){return null;}
    void createNotificationChannel(NotificationChannel ch){}
    void notify(int id,Notification value){current=value;}
}
class NotificationChannel {NotificationChannel(String s,String t,int n){} void setShowBadge(boolean b){} int getImportance(){return 1;}}
class Notification {
    static final int VISIBILITY_PRIVATE=1,FOREGROUND_SERVICE_IMMEDIATE=2;
    PendingIntent click;
    static class Action {static class Builder {Builder(Object i,String title,PendingIntent p){} Action build(){return new Action();}}}
    static class Builder {
        Notification n=new Notification();Builder(Context c,String channel){}
        Builder setContentIntent(PendingIntent click){n.click=click;return this;}
        Builder setContentTitle(String t){return this;} Builder setContentText(String t){return this;}
        Builder setSmallIcon(int i){return this;} Builder setVisibility(int v){return this;}
        Builder setOngoing(boolean b){return this;} Builder setOnlyAlertOnce(boolean b){return this;}
        Builder setForegroundServiceBehavior(int i){return this;} Builder addAction(Action a){return this;}
        Notification build(){return n;}
    }
}
class Network {}
class NetworkCapabilities {
    static final int TRANSPORT_WIFI=1,TRANSPORT_VPN=2;
    boolean hasTransport(int transport){return transport==TRANSPORT_WIFI;}
}
class ConnectivityManager {
    static class NetworkCallback {
        public void onAvailable(Network n){} public void onLost(Network n){}
        public void onCapabilitiesChanged(Network n,NetworkCapabilities caps){}
    }
    final Set<NetworkCallback> listeners=new LinkedHashSet<>();
    Network active=new Network();
    Network getActiveNetwork(){return active;}
    NetworkCapabilities getNetworkCapabilities(Network n){return n==null?null:new NetworkCapabilities();}
    void registerDefaultNetworkCallback(NetworkCallback cb,Handler h){listeners.add(cb);}
    void unregisterNetworkCallback(NetworkCallback cb){listeners.remove(cb);}
    void lost(){Network old=active;active=null;for(NetworkCallback cb:new ArrayList<>(listeners))cb.onLost(old);}
}
class NsdManager {
    static final int PROTOCOL_DNS_SD=1;
    interface RegistrationListener {
        void onServiceRegistered(NsdServiceInfo info);void onRegistrationFailed(NsdServiceInfo info,int code);
        void onServiceUnregistered(NsdServiceInfo info);void onUnregistrationFailed(NsdServiceInfo info,int code);
    }
    Set<RegistrationListener> records=new HashSet<>();
    void registerService(NsdServiceInfo info,int protocol,RegistrationListener l){records.add(l);l.onServiceRegistered(info);}
    void unregisterService(RegistrationListener l){records.remove(l);}
}
class NsdServiceInfo {
    String name;
    void setServiceName(String s){name=s;} String getServiceName(){return name;}
    void setServiceType(String s){} void setPort(int p){} void setNetwork(Network n){} void setAttribute(String k,String v){}
}
class AirPairProvider {static final Object URI=new Object();static byte[] mac;static byte[] current(Context c){return mac;}}
class AirTouchLink {
    static Intent receiver(Context c,byte[] key){Intent i=new Intent(c,AirActivity.class);i.pair=key;return i;}
    static boolean samePair(Intent i,byte[] key){return key!=null&&Arrays.equals(i.pair,key);}
}
class AirStandbySettings {}
class AirEndpoint {
    static AirContinuity.Route route;
    static AirContinuity.Route current(Network n,int port){return route;}
    static boolean absent(Network n,int port){return route==null;}
}
class NativeBridge {
    static final NativeBridge INSTANCE=new NativeBridge();
    static AirSession live;
    static int starts,stops;
    long nativeInit(RaopCallbackHandler cb,byte[] a,String n,String file,int w,int h,int hz){
        if(live!=null)throw new AssertionError("overlapping receiver owners");
        live=(AirSession)cb;return 1;
    }
    int nativeStart(long id,int port){starts++;return port;}
    String[] nativeRecords(long id,boolean audio){return new String[]{"key","value"};}
    String nativeGetRaopServiceName(long id){return "sound";}
    void nativeStop(long id){stops++;}
    void nativeDestroy(long id){live=null;}
}
class DisplayCaps {
    static String product(){return "Test tablet";}
    static PanelProfile panel(Context ignored){return new PanelProfile();}
}
class PanelProfile {
    final int width=2560,height=1600,fps=120;
    static String airName(String product){return "MorkSidePad - "+product;}
}
class AirPicture {
    interface Events {void frame(int w,int h,boolean h265);void inputRate(double fps,int hz);boolean pacing();void error();}
    static AirPicture decoder;
    final Events callback;
    final List<Integer> packets=new ArrayList<>();
    int w,h;boolean codec,closed;
    AirPicture(Surface s,Events events){decoder=this;callback=events;}
    void panel(int width,int height,int fps){this.w=width;this.h=height;}
    void size(int w,int h){this.w=w;this.h=h;}
    void frame(byte[] d,boolean h265){packets.add(d[d.length-1]&255);codec=h265;}
    void decoded(){callback.frame(w,h,codec);}
    void close(){closed=true;}
}
class AirActivity extends Context {
    private final Intent intent;AirSession session;int frames,ready,pins;boolean touchEligible,ended,forgotten;
    AirActivity(Intent intent){this.intent=intent;}
    Intent getIntent(){return intent;}
    boolean open(){session=AirStandby.open(this,new Surface());return session!=null;}
    void frame(int w,int h,boolean hevc){frames++;touchEligible=session.route()!=null;}
    void ready(String s){ready++;} void pair(String pin){pins++;}
    void inputRate(double fps,int hz){} boolean pacing(){return false;}
    boolean woke,userTookOver;
    void markWoken(){woke=true;}
    boolean canReturnToSleep(){return woke&&!userTookOver&&frames>0&&!ended;}
    void error(){endProjection();} void fail(String text){endProjection();}
    void senderLeft(){if(woke)PadScreenAdmin.lock(this,session);endProjection();}
    void unsaved(){throw new AssertionError("synthetic identity not saved");}
    void forgotten(boolean ok){forgotten=ok;}
    void endProjection(){ended=true;touchEligible=false;session.close();AirStandby.release(this);}
}
