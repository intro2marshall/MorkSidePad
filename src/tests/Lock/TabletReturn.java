package local.padside.touch;

import java.security.*;
import javax.net.ssl.SSLSocket;
import static local.padside.touch.Tablet.*;
import static local.padside.touch.TabletResume.*;

// JVM stand-in only for the Android notification service. The scheduler,
// foreground checks, task choice, authorization and reservation are production.
final class LanStandby {
    static Runnable cancel;
    static Gate owner;
    static void start(Gate page,Runnable r){cancel=r;owner=page;}
    static void stop(Gate page){if(page==owner){owner=null;cancel=null;}}
}
final class TabletReturn {
    static final byte[] id=new byte[16];
    static Receiver hidden(){
        Listener.SystemClock.now=1;
        Receiver r=new Receiver();
        Gate page=r.owner;
        java.util.function.Consumer<byte[]> sent=r.lockSent();
        check(LanStandby.owner==page);
        page.foreground=page.focused=page.showing=page.interactive=page.surface.valid=false;
        r.current=null;r.resumed=r.focused=false;
        sent.accept(id);r.streamEnded();page.ui.tick(700);
        check(r.wake.pending() && r.current==null && page.ui.expiry==null);
        Listener.SystemClock.now=86_400_000;
        page.interactive=true;page.deviceLocked=true;r.refreshResume();
        check(r.current==null && page.ui.timers.isEmpty());
        page.deviceLocked=false;page.locked=true;r.refreshResume();
        check(r.current==null && page.ui.timers.isEmpty());
        page.locked=false;r.refreshResume();r.refreshResume();
        check(r.advertised==null && page.ui.timers.size()==1 && page.moves==0);
        return r;
    }
    static Receiver waiting(){
        Receiver r=hidden();r.owner.ui.tick(750);
        check(r.current.returnOnly && r.owner.moves==0 && r.advertised.equals(LanProtocol.resumeService(id)));
        return r;
    }
    static void front(Receiver r){
        r.owner.foreground=r.owner.focused=r.owner.surface.valid=r.resumed=r.focused=true;
        r.refreshResume();
    }
    static void run()throws Exception{
        id[0]=22;
        Client disabled=new Client(tag->{throw new AssertionError();});
        disabled.disableNextResume();disabled.off();disabled.expectSignal();
        Receiver cancelled=hidden();
        LanStandby.cancel.run();
        check(!cancelled.wake.pending() && cancelled.owner.ui.timers.isEmpty() && cancelled.owner.ui.expiry==null);
        Receiver left=new Receiver();left.lockSent();left.streamEnded();left.owner.ui.tick(700);
        check(LanStandby.owner==null);
        Receiver switched=waiting();switched.owner.interactive=false;switched.screenOff();
        check(switched.current==null && !switched.wake.pending() && switched.advertised==null);
        Receiver silence=waiting();silence.owner.ui.tick(10000);
        check(silence.current==null && silence.owner.moves==0 && silence.advertised==null);
        Receiver expired=waiting();expired.owner.ui.expiry.run();
        check(expired.current==null && expired.owner.moves==0 && LanStandby.owner==null);
        Receiver noOverlay=hidden();noOverlay.owner.overlay=false;noOverlay.owner.ui.tick(750);
        check(noOverlay.current==null && noOverlay.owner.moves==0 && noOverlay.advertised==null);
        Receiver natural=hidden();natural.current=natural.new Attempt(null,false);
        front(natural);natural.owner.ui.tick(750);
        check(!natural.current.returnOnly && natural.advertised!=null && natural.owner.moves==0);
        System.out.println("PASS waiting offline while locked, natural foreground, notification cancellation, expiry, lock again, missing auto-fullscreen permission");
        KeyPairGenerator gen=KeyPairGenerator.getInstance("EC");
        gen.initialize(256);KeyPair signer=gen.generateKeyPair();
        for(String test:new String[]{"normal","badPeer","otherLock","newLock","changedTask","differentPage","blocked",
                "permissionRevoked","timeout","revoked","expired","alreadyForeground","fast","standard","cancelDuringReturn","focusLost"}){
            Receiver r=waiting();
            Gate page=r.owner;
            try(SSLSocket client=(SSLSocket)tls.getSocketFactory().createSocket()){
                Receiver.Attempt a=r.current;
                a.pending.set(client);
                if(test.equals("normal")){check(!a.reserve(client,r.network,null) && page.moves==0);continue;}
                if(test.equals("changedTask"))page.top=8;
                if(test.equals("differentPage"))page.task="other";
                if(test.equals("permissionRevoked"))page.overlay=false;
                if(test.equals("newLock"))page.locked=true;
                if(test.equals("blocked"))page.blocked=true;
                if(test.equals("revoked"))LanStandby.cancel.run();
                if(test.equals("expired"))Listener.SystemClock.now+=12_000;
                if(test.equals("alreadyForeground"))front(r);
                if(test.equals("cancelDuringReturn"))page.ui.transition=()->{r.clearResume();front(r);};
                if(test.equals("focusLost"))page.ui.transition=()->{front(r);page.focused=false;page.locked=true;};
                boolean success=test.equals("standard")||test.equals("fast")||test.equals("alreadyForeground");
                if(success)page.ui.transition=()->{
                    check(page.moves==1 && page.reserved==null);front(r);
                };
                byte[] request=id.clone();if(test.equals("otherLock"))request[0]++;
                KeyPair peer=test.equals("badPeer")?gen.generateKeyPair():signer;
                authorize(peer,signer.getPublic(),test.equals("fast")?0x59:0x58,request,
                    tag->a.reserve(client,r.network,tag),success);
                check((page.reserved==client)==success);
                check(page.moves==((test.equals("standard")||test.equals("fast")||test.equals("timeout")||
                    test.equals("cancelDuringReturn")||test.equals("focusLost"))?1:0));
                r.clearResume();
                check(!a.reserve(client,r.network,id) && page.moves<=1);
            }
        }
        System.out.println("PASS authenticated return from launcher, exact existing task, no touch or video before focus, wrong peer, ordinary video, stale ID, lost focus, denied launch and cancellation");
    }
}
