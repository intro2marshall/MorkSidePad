package local.padside.touch;

import java.net.Socket;
import java.util.function.Consumer;
import static local.padside.touch.Tablet.*;

/** Simulate the app shell around the production wireless-to-USB handoff. */
final class TabletWired {
    static class Host extends Gate {
        static final class Looper {
            static Thread myLooper(){return Thread.currentThread();}
            static Thread getMainLooper(){return Tablet.ui;}
        }
        static final class DisplayActivity {}
        static final class Intent {
            Intent(Host host, Class<?> value){}
            Intent putExtra(String key,Object value){return this;}
        }
        static final class Endpoint {
            String selected="SYNTHETIC";
            boolean enrolling,closed;
            boolean pairing(){return enrolling;}
            String selectedId(){return selected;}
            void close(){closed=true;}
        }
        static final class Reset {
            boolean stopped;
            void stop(){stopped=true;}
            void reset(){stopped=true;}
        }
        final Endpoint lan=new Endpoint();
        final Reset gestures=new Reset(),audio=new Reset(),editor=new Reset();
        int port,renderedEpoch,limit=30,allowedCodecs=2,fallbackLimit=30;
        boolean fastWifi=true,cancelled;
        String currentComputer=lan.selected,decoderProblem="previous session";
        Intent applied;
        @Override boolean hasUSBPort(){return port>1024&&port<=65535;}
        void setIntent(Intent intent){applied=intent;}
        void cancel(){cancelled=true;}
    }

    private static WiredGate connected()throws Exception{
        WiredGate activity=new WiredGate();
        activity.sequence=activity.renderedEpoch=20;
        activity.socket=tls.getSocketFactory().createSocket();
        activity.writer=new Object();
        check(activity.lease.enter());
        return activity;
    }
    private static void refuse(Consumer<WiredGate> change)throws Exception{
        WiredGate activity=connected();
        change.accept(activity);
        Socket link=activity.socket;
        check(!activity.acceptWiredReturn(link,20,47001,60));
        check(!activity.lan.closed&&!activity.cancelled&&activity.port==0&&activity.applied==null);
        check(!activity.gestures.stopped&&!activity.editor.stopped&&!activity.audio.stopped);
        check(!link.isClosed()&&ProjectionLease.busy(activity.dir));
        activity.lease.close();link.close();
    }
    static void run()throws Exception{
        Receiver owner=new Receiver();
        TabletResume.Listener.WiredReturn pending=owner.returning=owner.new WiredReturn();
        owner.streamEnded();
        check(owner.returning==pending&&!pending.cancelled&&!pending.control.isClosed());
        owner.screenOff();
        check(owner.returning==null&&pending.cancelled&&pending.control.isClosed());
        Receiver peerLost=new Receiver();
        pending=peerLost.returning=peerLost.new WiredReturn();
        pending.valid=false;
        peerLost.streamEnded();
        check(peerLost.returning==null&&pending.cancelled&&pending.control.isClosed());
        refuse(a->a.foreground=false);
        refuse(a->a.focused=false);
        refuse(a->a.locked=true);
        refuse(a->a.deviceLocked=true);
        refuse(a->a.interactive=false);
        refuse(a->a.full=false);
        refuse(a->a.rotating=true);
        refuse(a->a.controls=true);
        refuse(a->a.pendingUSB=new Object());
        refuse(a->a.trial=new Object());
        refuse(a->a.lan.enrolling=true);
        refuse(a->a.disconnected=true);
        refuse(a->a.alive=false);
        refuse(a->a.showing=false);
        refuse(a->a.wireless=false);
        refuse(a->a.writer=null);
        refuse(a->a.sequence++);
        refuse(a->a.renderedEpoch--);
        refuse(a->a.incoming=a.socket);
        refuse(a->a.reserved=a.socket);
        refuse(a->a.surface.valid=false);
        refuse(a->a.currentComputer="");
        refuse(a->a.lan.selected="OTHER");
        WiredGate activity=connected();
        Socket link=activity.socket;
        try(Socket other=tls.getSocketFactory().createSocket()){
            check(!activity.acceptWiredReturn(other,20,47001,60));
        }
        check(!activity.acceptWiredReturn(null,20,47001,60));
        for(int port:new int[]{-1,0,1024,65536})check(!activity.acceptWiredReturn(link,20,port,60));
        for(int fps:new int[]{-1,29,145})check(!activity.acceptWiredReturn(link,20,47001,fps));
        java.util.concurrent.FutureTask<Boolean> background=new java.util.concurrent.FutureTask<>(
                ()->activity.acceptWiredReturn(link,20,47001,60));
        new Thread(background).start();check(!background.get());
        check(!link.isClosed()&&activity.showing&&activity.wireless&&activity.sequence==20);
        check(activity.acceptWiredReturn(link,20,47001,120));
        check(link.isClosed()&&!activity.showing&&!activity.wireless&&activity.sequence==21);
        check(activity.lan.closed&&activity.cancelled&&activity.port==47001&&activity.applied!=null);
        check(activity.gestures.stopped&&activity.editor.stopped&&activity.audio.stopped);
        check(activity.limit==120&&activity.allowedCodecs==3&&activity.fallbackLimit==144&&activity.decoderProblem.isEmpty());
        check(!activity.acceptWiredReturn(link,20,47001,120)&&ProjectionLease.busy(activity.dir));
        activity.socket=new Socket();
        check(!activity.finishUSB(link)&&activity.port==47001&&ProjectionLease.busy(activity.dir));
        check(activity.finishUSB(activity.socket)&&activity.port==0&&activity.wireless&&!ProjectionLease.busy(activity.dir));
        check(!activity.finishUSB(activity.socket));
        activity.socket.close();
        WiredGate handoff=connected();
        check(!handoff.finishUSB(handoff.socket));
        handoff.port=46222;handoff.wireless=false;handoff.reserved=new Socket();
        check(handoff.finishUSB(handoff.socket)&&handoff.port==0&&handoff.wireless&&ProjectionLease.busy(handoff.dir));
        handoff.socket.close();handoff.socket=null;
        handoff.releaseLan(handoff.reserved);check(!ProjectionLease.busy(handoff.dir));
        System.out.println("PASS explicit USB goodbye releases promptly and never steals a pending Wi-Fi handoff");
        System.out.println("PASS authenticated wired return requires same TLS socket, selected host and active foreground session");
    }
}
