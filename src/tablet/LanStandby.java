package local.padside.touch;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.provider.Settings;
import java.lang.ref.WeakReference;
import java.util.UUID;

// Main process, main thread only. The Activity owns the callback, unlock
// receiver and resume deadline. This service never owns a display or socket.
public final class LanStandby extends Service {
    private static final String CHANNEL="wireless_resume",CANCEL="local.padside.touch.CANCEL_RESUME";
    private static final int NOTICE=2163;
    private static final class Request {
        final String id=UUID.randomUUID().toString();
        final WeakReference<DisplayActivity> owner;
        final WeakReference<Runnable> cancel;
        Request(DisplayActivity page,Runnable action){
            owner=new WeakReference<>(page);cancel=new WeakReference<>(action);
        }
    }
    private static Request wanted;
    private static LanStandby active;
    private Request visible;
    private PendingIntent button;
    private int lastStart;

    private static boolean allowed(Context context){
        if(Build.VERSION.SDK_INT<33 || !Settings.canDrawOverlays(context) ||
           context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)!=PackageManager.PERMISSION_GRANTED ||
           context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED)return false;
        NotificationManager manager=context.getSystemService(NotificationManager.class);
        if(manager==null || !manager.areNotificationsEnabled())return false;
        NotificationChannel channel=manager.getNotificationChannel(CHANNEL);
        return channel==null || channel.getImportance()!=NotificationManager.IMPORTANCE_NONE;
    }
    static void start(DisplayActivity owner,Runnable onCancel){
        if(owner.isFinishing() || owner.isDestroyed() || !owner.wirelessRendered(owner.sequence))return;
        try{
            if(allowed(owner)){
                wanted=new Request(owner,onCancel);
                // Always launched from visible video. Promote immediately on
                // delivery, unless the Activity already cancelled this start.
                if(owner.startService(new Intent(owner,LanStandby.class).setIdentifier(wanted.id))!=null)return;
            }
        }catch(RuntimeException unavailable){}
        stop(owner);
    }
    static void stop(DisplayActivity owner){
        if(wanted==null || wanted.owner.get()!=owner)return;
        wanted=null;
        if(active!=null)active.end();
    }
    @Override public IBinder onBind(Intent intent){return null;}
    @Override public int onStartCommand(Intent intent,int flags,int startId){
        lastStart=startId;
        Request request=wanted;
        DisplayActivity page=request==null?null:request.owner.get();
        if(page==null || page.isDestroyed() || page.isFinishing()){
            wanted=null;end();return START_NOT_STICKY;
        }
        // Identifier participates in PendingIntent identity. An old action
        // cannot be retargeted by a new notification, even after process death.
        if(intent==null || !request.id.equals(intent.getIdentifier()))return START_NOT_STICKY;
        Runnable cancel=request.cancel.get();
        if(CANCEL.equals(intent.getAction())){
            if(visible==request){
                wanted=null;end();
                if(cancel!=null)cancel.run();
            }
            return START_NOT_STICKY;
        }
        try{
            if(cancel==null || !allowed(this)){wanted=null;end();}
            else if(visible!=request){
                NotificationChannel channel=new NotificationChannel(CHANNEL,"无线副屏自动恢复",NotificationManager.IMPORTANCE_LOW);
                channel.setShowBadge(false);
                getSystemService(NotificationManager.class).createNotificationChannel(channel);
                if(button!=null)button.cancel();
                Intent action=new Intent(this,LanStandby.class).setAction(CANCEL).setIdentifier(request.id);
                button=PendingIntent.getService(this,0,action,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_ONE_SHOT);
                Notification note=new Notification.Builder(this,CHANNEL).setSmallIcon(R.drawable.air_status)
                    .setContentTitle("MorkSidePad · 无线副屏").setContentText("解锁平板后将尝试恢复无线副屏")
                    .setVisibility(Notification.VISIBILITY_PRIVATE).setOngoing(true).setOnlyAlertOnce(true)
                    .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                    .addAction(new Notification.Action.Builder(null,"取消自动恢复",button).build()).build();
                startForeground(NOTICE,note,ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE);
                active=this;visible=request;
            }
        }catch(RuntimeException unavailable){wanted=null;end();}
        return START_NOT_STICKY;
    }
    private void end(){
        if(active==this)active=null;
        if(button!=null){button.cancel();button=null;}
        visible=null;
        stopForeground(STOP_FOREGROUND_REMOVE);
        stopSelfResult(lastStart);
    }
    @Override public void onDestroy(){
        if(active==this)active=null;
        if(wanted==visible)wanted=null;
        if(button!=null)button.cancel();
        super.onDestroy();
    }
}
