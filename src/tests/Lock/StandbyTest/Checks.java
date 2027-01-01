package local.padside.touch;

import java.util.ArrayDeque;

// JVM-only Android stand-ins. Commands are deliberately delivered out of order.
class Build {static class VERSION {static int SDK_INT=33;}}
class Settings {static boolean overlay=true;static boolean canDrawOverlays(Context c){return overlay;}}
class Manifest {static class permission {static String BLUETOOTH_CONNECT="bt",POST_NOTIFICATIONS="post";}}
class ServiceInfo {static final int FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE=16;}
class PackageManager {static final int PERMISSION_GRANTED=0;}
class R {static class drawable {static final int air_status=1;}}
interface IBinder {}
class Intent {
    String id,action;
    Intent(Context c,Class<?> service){Checks.ok(service==LanStandby.class);}
    Intent setIdentifier(String value){id=value;return this;}
    String getIdentifier(){return id;}
    Intent setAction(String value){action=value;return this;}
    String getAction(){return action;}
}
class Context {
    static final ArrayDeque<Intent> pending=new ArrayDeque<>();
    static final NotificationManager notices=new NotificationManager();
    static String denied="";
    static boolean blocked;
    int checkSelfPermission(String name){return name.equals(denied)?-1:0;}
    <T>T getSystemService(Class<T> type){return type.cast(notices);}
    Object startService(Intent i){
        if(blocked)throw new IllegalStateException();
        pending.add(i);return i;
    }
}
class DisplayActivity extends Context {
    boolean showing=true,gone;
    int sequence,cancelled;
    Runnable cancel=()->cancelled++;
    boolean isFinishing(){return gone;}
    boolean isDestroyed(){return gone;}
    boolean wirelessRendered(int epoch){return showing;}
    void start(){LanStandby.start(this,cancel);}
}
class Service extends Context {
    static final int START_NOT_STICKY=2,STOP_FOREGROUND_REMOVE=1;
    Notification noteShown;
    int last,stopped;
    boolean blockedPromotion;
    public IBinder onBind(Intent i){throw new AssertionError();}
    public int onStartCommand(Intent i,int flags,int id){throw new AssertionError();}
    public void onDestroy(){}
    void startForeground(int id,Notification note,int mode){
        Checks.ok(id!=2150 && mode==16);
        if(blockedPromotion)throw new SecurityException();
        noteShown=note;
    }
    void stopForeground(int mode){Checks.ok(mode==1);noteShown=null;}
    boolean stopSelfResult(int id){Checks.ok(id==last);stopped++;return true;}
    void deliver(Intent i){Checks.ok(onStartCommand(i,0,++last)==START_NOT_STICKY);}
    void next(){deliver(pending.remove());}
}
class NotificationManager {
    static final int IMPORTANCE_NONE=0,IMPORTANCE_LOW=2;
    boolean enabled=true;
    NotificationChannel channel;
    boolean areNotificationsEnabled(){return enabled;}
    NotificationChannel getNotificationChannel(String id){return channel;}
    void createNotificationChannel(NotificationChannel c){if(channel==null)channel=c;}
}
class NotificationChannel {
    int level;
    NotificationChannel(String id,String name,int importance){Checks.ok(!id.equals("airplay_standby"));level=importance;}
    int getImportance(){return level;}
    void setShowBadge(boolean badge){Checks.ok(!badge);}
}
class PendingIntent {
    static final int FLAG_IMMUTABLE=1,FLAG_ONE_SHOT=2;
    Intent intent;
    boolean cancelled;
    static PendingIntent getService(Context c,int code,Intent i,int flags){
        Checks.ok(i.id!=null && flags==3);
        PendingIntent result=new PendingIntent();result.intent=i;return result;
    }
    void cancel(){cancelled=true;}
}
class Notification {
    static final int VISIBILITY_PRIVATE=0,FOREGROUND_SERVICE_IMMEDIATE=1;
    PendingIntent button;
    static class Action {
        static class Builder {
            PendingIntent button;
            Builder(Object icon,String name,PendingIntent action){Checks.ok(name.equals("取消自动恢复"));button=action;}
            PendingIntent build(){return button;}
        }
    }
    static class Builder {
        Notification note=new Notification();
        Builder(Context c,String channel){}
        Builder setSmallIcon(int icon){return this;}
        Builder setContentTitle(String title){return this;}
        Builder setContentText(String text){Checks.ok(text.contains("解锁"));return this;}
        Builder setVisibility(int visibility){return this;}
        Builder setOngoing(boolean value){return this;}
        Builder setOnlyAlertOnce(boolean value){return this;}
        Builder setForegroundServiceBehavior(int behavior){return this;}
        Builder addAction(PendingIntent button){note.button=button;return this;}
        Notification build(){return note;}
    }
}

public final class Checks extends Context {
    static int count;
    static void ok(boolean pass){if(!pass)throw new AssertionError("check "+count);count++;}
    public static void main(String[] args){
        DisplayActivity one=new DisplayActivity(),two=new DisplayActivity();
        LanStandby s=new LanStandby();
        ok(s.onBind(null)==null);
        Build.VERSION.SDK_INT=32;one.start();Build.VERSION.SDK_INT=33;
        Settings.overlay=false;one.start();Settings.overlay=true;
        notices.enabled=false;one.start();notices.enabled=true;
        denied="bt";one.start();denied="post";one.start();denied="";
        notices.channel=new NotificationChannel("test","",0);one.start();notices.channel=null;
        one.showing=false;one.start();one.showing=true;
        blocked=true;one.start();blocked=false;
        ok(pending.isEmpty());
        one.start();LanStandby.stop(one);s.next();ok(s.noteShown==null);
        one.start();Settings.overlay=false;s.next();Settings.overlay=true;ok(s.noteShown==null);
        one.start();s.blockedPromotion=true;s.next();s.blockedPromotion=false;ok(s.noteShown==null);
        one.start();one.gone=true;s.next();one.gone=false;ok(s.noteShown==null);

        one.start();LanStandby.stop(one);two.start();
        s.next();ok(s.noteShown==null);
        s.next();ok(s.noteShown!=null);
        PendingIntent old=s.noteShown.button;
        one.start();LanStandby.stop(two);s.deliver(old.intent);s.next();
        PendingIntent current=s.noteShown.button;
        ok(old.cancelled && !old.intent.id.equals(current.intent.id));
        s.deliver(old.intent);ok(two.cancelled==0 && s.noteShown.button==current);
        s.deliver(current.intent);s.deliver(current.intent);
        ok(one.showing && one.cancelled==1 && current.cancelled && s.noteShown==null);

        one.cancel=()->{one.cancelled++;two.start();};
        one.start();s.next();Intent action=s.noteShown.button.intent;
        s.deliver(action);ok(one.cancelled==2 && one.showing);
        LanStandby replacement=new LanStandby();
        replacement.next();s.onDestroy();replacement.deliver(action);
        ok(replacement.noteShown!=null && two.cancelled==0);
        LanStandby.stop(one);ok(replacement.noteShown!=null);
        LanStandby.stop(two);ok(replacement.noteShown==null);
        replacement.onDestroy();
        LanStandby empty=new LanStandby();empty.deliver(null);empty.deliver(action);
        ok(empty.noteShown==null && pending.isEmpty() && two.showing);
        System.out.println("PASS "+count+" wireless standby permission, notification, cancellation and stale-start checks");
    }
}
