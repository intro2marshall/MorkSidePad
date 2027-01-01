package local.padside.touch;

import java.io.*;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Consumer;
import javax.net.ssl.*;

// No network, Android framework or stored identities. Use unconnected sockets
// for the production TLS type check, a deterministic clock and a recording sink.
public final class Tablet {
    static final Thread ui=Thread.currentThread();
    static final byte[] signal={15,0,0,0,0};
    static SSLContext tls;
    static int count;
    static void check(boolean ok){if(!ok)throw new AssertionError();count++;}
    static ByteBuffer bytes(String value){return ByteBuffer.wrap(value.getBytes(StandardCharsets.US_ASCII));}

    static class Host {
        boolean wireless=true,showing=true,interactive=true,locked,deviceLocked,rotating;
        int sequence,sdk=35,moves,top=7;
        boolean overlay=true,blocked,multi,pip;
        String task="display";
        static class Settings {static boolean canDrawOverlays(Host page){return page.overlay;}}
        class ActivityManager {
            class RecentTaskInfo { int taskId=top;String topActivity=task; }
            class AppTask {
                RecentTaskInfo getTaskInfo(){return new RecentTaskInfo();}
                void moveToFront(){
                    if(blocked)throw new SecurityException();
                    moves++;
                }
            }
            List<AppTask> getAppTasks(){return Collections.singletonList(new AppTask());}
        }
        boolean isInMultiWindowMode(){return multi;}
        boolean isInPictureInPictureMode(){return pip;}
        int getTaskId(){return 7;}
        String getComponentName(){return "display";}
        boolean wirelessRendered(int epoch){return foreground && showing && wireless && epoch==sequence;}
        boolean foreground=true,focused=true,alive=true,full=true;
        boolean disconnected,controls,usbPort;
        Object pendingUSB;
        final File dir=new File(System.getProperty("mork.leases"),UUID.randomUUID().toString());
        final ProjectionLease lease=new ProjectionLease(dir);
        Host(){if(!dir.mkdir())throw new AssertionError("fixture directory");}
        static class Home {
            boolean protecting;
            void waiting(String value){check(!value.isEmpty());}
            boolean protectedPage(){return protecting;}
        }
        final Home home=new Home();
        boolean controlsVisible(){return controls;}
        boolean hasUSBPort(){return usbPort;}
        String message;
        void lanStatus(String value){message=value;}
        Socket socket,incoming,reserved;
        final Object transportLock=new Object();
        Object writer,trial;
        final Surface surface=new Surface();
        final Ui ui=new Ui();
        static final class Surface {boolean valid=true;boolean isValid(){return valid;}}
        static final class Ui {
            Runnable expiry;
            boolean post(Runnable action){action.run();return true;}
            Runnable transition;
            int checks;
            final Map<Long,Runnable> timers=new HashMap<>();
            void postDelayed(Runnable action,long delay){
                if(delay==60000){check(expiry==null);expiry=action;}
                else if(delay==50){
                    if(transition==null)return; // Simulate a system that declines the task switch.
                    Runnable next=transition;transition=null;checks++;next.run();action.run();
                }else check(timers.put(delay,action)==null);
            }
            void tick(long delay){timers.remove(delay).run();}
            void removeCallbacks(Runnable action){
                if(expiry==action)expiry=null;
                timers.values().removeIf(t->t==action);
            }
        }
        boolean hasWindowFocus(){return focused;}
        boolean fullPanel(){return full;}
        boolean isDestroyed(){return false;}
        LanScreenLock lockNotice;
        final class PowerManager { boolean isInteractive(){return interactive;} }
        final class KeyguardManager {
            boolean isKeyguardLocked(){return locked;}
            boolean isDeviceLocked(){return deviceLocked;}
        }
        <T>T getSystemService(Class<T> type){
            return type.cast(type==ActivityManager.class?new ActivityManager():type==PowerManager.class?new PowerManager():new KeyguardManager());
        }
        boolean isFinishing(){return false;}
        boolean isChangingConfigurations(){return rotating;}
        void endSocket(Socket peer){
            try{peer.close();}catch(IOException e){throw new AssertionError(e);}
        }
    }

    static final class Client extends Gate {
        final Socket link;
        final Object mutex=new Object();
        final Map<Long,Runnable> timers=new HashMap<>();
        final CountDownLatch wrote=new CountDownLatch(1),closed=new CountDownLatch(1);
        final ByteArrayOutputStream sink=new ByteArrayOutputStream(){
            @Override public void flush()throws IOException{
                if(Thread.currentThread()==Tablet.ui || !Thread.holdsLock(mutex))throw new AssertionError();
                if(fail)throw new IOException("test");
                wrote.countDown();
            }
        };
        boolean fail;
        final LanScreenLock session;
        Client()throws Exception{this(null);}
        Client(Consumer<byte[]> sent)throws Exception{
            socket=link=tls.getSocketFactory().createSocket();
            lockNotice=session=new LanScreenLock(link,new DataOutputStream(sink),mutex,
                (action,ms)->check(timers.put(ms,action)==null),()->{
                    try{link.close();}catch(IOException e){throw new AssertionError(e);}
                    closed.countDown();
                },sent);
        }
        void pause(){pauseVideo(false);close();}
        void off(){interactive=false;pauseVideo(true);}
        void tick(long ms){timers.remove(ms).run();}
        void expectSignal()throws Exception{
            check(session.ending() && wrote.await(2,TimeUnit.SECONDS));
            synchronized(mutex){
                check(!link.isClosed());
                check(Arrays.equals(signal,sink.toByteArray()));
            }
        }
        void expectSilent(){check(link.isClosed() && sink.size()==0);}
        void expectSilentAfterSignal(){check(link.isClosed()&&Arrays.equals(signal,sink.toByteArray()));}
    }

    static void ownership()throws Exception{
        Gate page=new Gate();
        page.showing=false;
        try(Socket first=new Socket();Socket second=new Socket();ProjectionLease air=new ProjectionLease(page.dir)){
            check(air.enter());
            check(!page.reserveLan(first)&&page.reserved==null);
            air.close();
            page.disconnected=true;
            check(!page.reserveLan(first));
            page.disconnected=false;
            page.pendingUSB=new Object();
            check(!page.reserveLan(first));
            page.pendingUSB=null;
            page.controls=page.home.protecting=true;
            check(!page.reserveLan(first));
            page.home.protecting=false;
            page.locked=true;
            check(!page.reserveLan(first));
            page.locked=false;
            check(page.reserveLan(first));
            check(!page.reserveLan(second)&&page.reserved==first&&!air.enter());
            page.releaseLan(second);
            check(page.reserved==first&&!air.enter());
            page.releaseLan(first);
            check(page.reserved==null&&air.enter());
            air.close();
            check(page.reserveLan(second));
            page.usbPort=true;
            page.releaseLan(second);
            check(!air.enter());
            page.lease.close();
            check(air.enter());
        }
        Receiver pending=new Receiver();
        pending.adding=pending.current;
        pending.screenOff();
        check(pending.current==null&&!pending.pairing()&&pending.owner.message!=null);
        System.out.println("PASS competing AirPlay, USB and Wi-Fi requests, management, rejection, lock and stale reservation release");
    }

    public static void main(String[] args)throws Exception{
        ownership();
        tls=SSLContext.getInstance("TLSv1.3");
        tls.init(new KeyManager[0],new TrustManager[0],null);
        Client active=new Client();
        ByteBuffer cap=bytes("PSLOCK01");
        check(LanScreenLock.advertised(true,active.link,0x85,cap));
        check(!LanScreenLock.advertised(false,active.link,0x85,cap));
        try(Socket usb=new Socket()){check(!LanScreenLock.advertised(true,usb,0x85,cap));}
        check(!LanScreenLock.advertised(true,active.link,0x82,cap));
        for(String malformed:new String[]{"PSLOCK0","PSLOCK011","PSLOCK02","PSAUDIO1","00000000"})
            check(!LanScreenLock.advertised(true,active.link,0x85,bytes(malformed)));
        check(cap.position()==0);

        active.pauseVideo(true); // stale broadcast, currently unlocked
        check(active.showing && !active.session.ending());
        active.locked=true;active.pause();active.off();active.pause();
        active.expectSignal();
        active.session.readerEnded(); // Mac FIN
        check(active.link.isClosed());
        Client replacement=new Client();
        active.tick(400);
        check(!replacement.link.isClosed() && !replacement.session.ending());
        replacement.session.readerEnded(); // Wi-Fi loss without lock
        replacement.expectSilent();

        Client rotation=new Client();
        rotation.rotating=true;rotation.pause();rotation.expectSilent();
        Client legacy=new Client();
        legacy.lockNotice=null;legacy.off();legacy.pause();legacy.expectSilent();
        Client credentials=new Client();
        credentials.deviceLocked=true;credentials.pause();
        credentials.expectSignal();credentials.tick(400);

        Client delayed=new Client();
        delayed.pause();delayed.pause(); // onPause then surfaceDestroyed
        check(delayed.session.ending() && !delayed.link.isClosed() && delayed.sink.size()==0);
        delayed.off();delayed.tick(250);
        delayed.expectSignal();
        delayed.tick(400); // no FIN
        check(delayed.link.isClosed());

        Client probe=new Client();
        probe.pause();probe.session.readerEnded(); // codec failed before screen broadcast
        probe.locked=true;probe.tick(250);
        probe.expectSignal();probe.tick(400);

        Client home=new Client();
        home.pause();home.tick(250);home.off();
        home.expectSilent();

        Client quickResume=new Client();
        quickResume.pause();quickResume.session.resumed();quickResume.locked=true;
        quickResume.tick(250);quickResume.off();quickResume.expectSilent();

        Client stop=new Client(id->{throw new AssertionError("manual stop requested a wake");});
        stop.session.stopWithoutResume();
        stop.close();
        stop.session.stopWithoutResume();
        stop.session.pause(true,()->true);
        stop.expectSignal();
        stop.session.readerEnded();
        stop.expectSilentAfterSignal();
        Client stoppedWhileBusy=new Client(id->{throw new AssertionError("manual stop callback");});
        synchronized(stoppedWhileBusy.mutex){
            stoppedWhileBusy.session.stopWithoutResume();
            stoppedWhileBusy.session.readerEnded();
            check(stoppedWhileBusy.session.ending()&&!stoppedWhileBusy.link.isClosed());
            stoppedWhileBusy.tick(400);stoppedWhileBusy.expectSilent();
        }
        Client pendingStop=new Client(id->{throw new AssertionError("manual stop over pending lock");});
        pendingStop.pause();pendingStop.session.stopWithoutResume();pendingStop.tick(250);
        pendingStop.expectSignal();pendingStop.tick(400);pendingStop.expectSilentAfterSignal();
        System.out.println("PASS explicit wireless disconnect sends one terminal notice, no unlock ID or retries");
        Client congested=new Client();
        synchronized(congested.mutex){
            congested.off();congested.tick(400);
            congested.expectSilent();
        }

        Client error=new Client();
        error.fail=true;error.off();
        check(error.closed.await(2,TimeUnit.SECONDS));
        error.tick(400);
        TabletResume.run();
        System.out.println("PASS Android wireless lock: "+count+" capability, ordering, flush and timeout checks");
        TabletReturn.run();
        TabletWired.run();
        System.out.println("PASS "+count+" combined lock and automatic return checks");
    }
}
