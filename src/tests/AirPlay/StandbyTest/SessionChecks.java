package local.padside.touch;

import java.io.File;
import java.lang.reflect.Field;
import java.net.InetAddress;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.TimeUnit;

final class SessionChecks extends Context {
    static ExecutorService worker;
    static AirStandby service;
    static int checks;
    static byte[] digest(int tag){byte[] d=new byte[32];d[0]=(byte)tag;return d;}
    static byte[] peer(int tag){byte[] d=new byte[65];d[0]=4;d[1]=(byte)tag;return d;}
    static AirContinuity.Route route(int end)throws Exception{
        return new AirContinuity.Route(11,InetAddress.getByName("192.0.2.1"),InetAddress.getByName("192.0.2."+end));
    }
    static void check(boolean pass,String label){if(!pass)throw new AssertionError(label);checks++;}
    static void flush()throws Exception{
        for(int i=0;i<3;i++){worker.submit(()->{}).get(3,TimeUnit.SECONDS);Handler.drain();}
    }
    static void advance(long ms)throws Exception{SystemClock.now+=ms;flush();}
    static void nal(AirSession s,int type,int tag){
        s.onVideoData(new byte[]{0,0,0,1,(byte)(type<<1),1,(byte)tag},0,true);
    }
    static void picture(AirSession s){
        s.onVideoSize(2304,1440,2304,1440);
        nal(s,32,1);nal(s,33,2);nal(s,34,3);nal(s,19,4);
    }
    static void manual()throws Exception{
        AirActivity p=new AirActivity(new Intent(null,AirActivity.class));
        check(p.open(),"manual receiver");flush();
        AirSession s=p.session;
        check(p.ready==1&&!s.remembers(),"empty register");
        s.onDisplayPin("1234");flush();
        check(p.pins==1&&s.airClient(digest(1),true),"foreground registration");
        picture(s);
        check(!s.remembers()&&s.route()==null,"unconfirmed before decoder");
        AirPicture.decoder.decoded();flush();
        check(p.touchEligible&&s.remembers()&&AirStandby.remembers(p),"confirmed on first frame");
        p.endProjection();flush();
    }
    static AirSession begin()throws Exception{
        net.active=new Network();locked=off=false;Settings.overlays=true;launches=0;latest=null;
        AirPairProvider.mac=peer(1);AirEndpoint.route=route(2);AirPicture.decoder=null;
        service=new AirStandby();service.onCreate();
        check(AirStandby.enable(service),"enable after enrollment");
        check(service.onStartCommand(null,0,1)==Service.START_STICKY,"listener start");flush();
        check(NativeBridge.live!=null&&nsd.records.size()==2,"dual service publication");
        return NativeBridge.live;
    }
    static void end()throws Exception{
        AirStandby.disable(service);service.onDestroy();flush();
        check(net.listeners.isEmpty()&&nsd.records.isEmpty()&&resolver.observer==null&&
            NativeBridge.live==null&&NativeBridge.starts==NativeBridge.stops,"complete listener teardown");
    }
    static PendingIntent offer(AirSession s)throws Exception{
        check(s.airClient(digest(1),false),"returning sender");
        picture(s);flush();
        check(s.claimable()&&AirPicture.decoder==null&&s.route()==null,"offer before Surface or touch");
        return notices.current.click;
    }
    static void rejected()throws Exception{
        for(int mode=0;mode<7;mode++){
            AirSession s=begin();
            switch(mode){
                case 0:break;
                case 1:check(!s.airClient(digest(2),false),"unknown sender");break;
                case 2:check(!s.airClient(digest(2),true),"no background pairing");break;
                case 3:s.onDisplayPin("1234");break;
                case 4:s.airClient(digest(1),false);AirEndpoint.route=null;break;
                case 5:s.airClient(digest(1),false);AirPairProvider.mac=null;break;
                case 6:s.airClient(digest(1),false);locked=true;break;
            }
            picture(s);flush();
            check(launches==0&&!s.claimable()&&AirPicture.decoder==null,"rejected offer "+mode);
            end();
        }
        System.out.println("PASS no wake on unauthenticated, unknown, registering, PIN, missing route/pair or locked sender");
    }
    static void happy()throws Exception{
        AirSession s=begin();int starts=NativeBridge.starts;
        s.onConnectionDestroy();flush();check(s==NativeBridge.live,"ignore idle probe");
        check(s.airClient(digest(1),false),"returning sender");
        s.onVideoSize(2304,1440,2304,1440);
        nal(s,32,1);nal(s,33,2);nal(s,34,3);nal(s,1,8);flush();
        check(launches==0&&!s.claimable(),"no wake on parameters and P-frame");
        nal(s,19,4);nal(s,1,5);nal(s,1,6);flush();
        check(launches==1&&s.claimable()&&s.route()==null,"one wake on first IDR");
        PendingIntent open=notices.current.click;
        AirActivity p=new AirActivity(open.open);
        check(p.open()&&p.session==s&&!s.claimable()&&open.cancelled,"one handoff, same native session");
        check(!new AirActivity(open.open).open(),"duplicate claim");
        nal(s,1,7);flush();
        AirPicture decoder=AirPicture.decoder;
        check(decoder.w==2304&&decoder.h==1440&&decoder.codec&&decoder.packets.equals(Arrays.asList(3,4,5,6,7)),
            "parameter sets, buffered IDR and live frame retained in order");
        check(!p.touchEligible&&s.route()==null&&p.frames==0&&NativeBridge.starts==starts,"no early touch or second listener");
        decoder.decoded();
        check(p.touchEligible&&p.frames==1&&s.route().same(AirEndpoint.route),"touch route follows decoded picture");
        s.onConnectionReset(0);flush();
        check(p.ended&&!p.touchEligible&&decoder.closed,"disconnect closes visible session");
        decoder.decoded();check(p.frames==1&&!new AirActivity(open.open).open(),"stale frame and replay rejected");
        advance(700);check(NativeBridge.live!=null&&NativeBridge.live!=s,"standby resumes with fresh session");
        end();
        System.out.println("PASS authenticated screen handoff, ordered GOP, deferred touch eligibility, duplicate claim, disconnect and restart");
    }
    static void stale()throws Exception{
        for(int mode=0;mode<6;mode++){
            AirSession s=begin();Settings.overlays=false;
            PendingIntent open=offer(s);check(launches==0,"notification fallback");
            switch(mode){
                case 0:AirPairProvider.mac=peer(9);break;
                case 1:AirEndpoint.route=route(3);break;
                case 2:net.lost();flush();break;
                case 3:locked=true;break;
                case 4:advance(AirInvite.WINDOW);break;
                case 5:
                    s.onConnectionDestroy();
                    check(!s.claimable()&&!new AirActivity(open.open).open(),"cannot claim while verifying a closed connection");
                    advance(180);break;
            }
            check(!new AirActivity(open.open).open()&&AirPicture.decoder==null,"stale offer "+mode);
            end();
        }
        System.out.println("PASS blocked launch, changed pair, changed route, network loss, lock, expiry and departure");
    }
    static void changedFormat()throws Exception{
        AirSession s=begin();PendingIntent open=offer(s);
        s.onVideoSize(1920,1200,1920,1200);
        AirActivity p=new AirActivity(open.open);
        check(p.open(),"claim survives a new video format");flush();
        check(AirPicture.decoder==null&&s.route()==null,"discard old resolution");
        nal(s,32,11);nal(s,33,12);nal(s,34,13);nal(s,1,14);flush();
        check(AirPicture.decoder==null&&p.frames==0,"no display without new IDR");
        nal(s,19,15);nal(s,1,16);flush();
        AirPicture decoder=AirPicture.decoder;
        check(decoder.w==1920&&decoder.h==1200&&decoder.packets.equals(Arrays.asList(13,15,16)),
            "only the complete new format reaches the display");
        check(!p.touchEligible&&launches==1,"no second offer");
        decoder.decoded();check(p.touchEligible,"route after new decoded frame");
        p.endProjection();end();
        System.out.println("PASS resolution change during handoff waits for a new keyframe");
    }
    static void controlProbe()throws Exception{
        for(int mode=0;mode<4;mode++){
            AirSession s=begin();AirActivity p=new AirActivity(offer(s).open);
            check(p.open(),"claim before control socket disconnect");flush();
            AirPicture.decoder.decoded();check(s.route()!=null,"active input route");
            s.onConnectionDestroy();
            check(s.route()==null,"suspend touch immediately");
            if(mode==3){
                s.onConnectionReset(0);flush();
                check(p.ended,"reset does not wait for departure timer");
            }else{
                advance(179);check(!p.ended&&s.route()==null,"do not decide early");
                if(mode==2)AirEndpoint.route=route(4);
                if(mode!=1)nal(s,1,12);
                advance(1);
                if(mode==0){
                    check(!p.ended&&s.route()!=null,"same stream recovered");
                    p.endProjection();
                }else check(p.ended&&s.route()==null,"disconnect requires matching route and a new frame");
            }
            end();
        }
        System.out.println("PASS 180 ms control disconnect grace, same-stream recovery, route switch, no fresh frames and immediate reset");
    }
    static void lifecycle()throws Exception{
        Context c=new Context();
        AirStandby.Restore boot=new AirStandby.Restore();
        Intent restart=new Intent(c,null).setAction(Intent.ACTION_BOOT_COMPLETED);
        int starts=serviceStarts;
        boot.onReceive(c,restart);
        check(serviceStarts==starts,"off by default");
        AirPairProvider.mac=peer(1);
        nearby=false;check(!AirStandby.enable(c),"no nearby permission");
        nearby=true;notifications=false;check(!AirStandby.enable(c),"no notifications");
        notifications=true;check(AirStandby.enable(c),"visible opt-in");
        check(serviceStarts==starts+1,"one explicit start");
        notifications=false;boot.onReceive(c,restart);
        notifications=true;boot.onReceive(c,new Intent(c,null).setAction("other"));
        check(serviceStarts==starts+1,"no unapproved or unrelated start");
        boot.onReceive(c,restart);boot.onReceive(c,new Intent(c,null).setAction(Intent.ACTION_MY_PACKAGE_REPLACED));
        check(serviceStarts==starts+3,"boot and update restore an enabled service");
        AirStandby.disable(c);
        boot.onReceive(c,restart);check(serviceStarts==starts+3,"disable survives reboot");
        AirSession s=begin();
        locked=true;screenListener.onReceive(service,new Intent(c,null).setAction(Intent.ACTION_SCREEN_OFF));flush();
        check(NativeBridge.live==null&&nsd.records.isEmpty(),"no locked discovery");
        locked=false;screenListener.onReceive(service,new Intent(c,null).setAction(Intent.ACTION_USER_PRESENT));flush();
        check(NativeBridge.live!=null&&NativeBridge.live!=s&&nsd.records.size()==2,"new discovery after unlock");
        Settings.overlays=false;
        PendingIntent tap=offer(NativeBridge.live);
        check(launches==0,"no unsolicited foreground display");
        AirActivity receiver=new AirActivity(tap.open);
        check(receiver.open(),"notification can claim without overlay approval");flush();
        check(receiver.frames==0,"notification is not touch approval");
        AirPicture.decoder.decoded();check(receiver.touchEligible,"visible decoded frame required");
        receiver.endProjection();end();
        System.out.println("PASS explicit opt-in, permission denials, boot/update restore, disable, unlock and actual notification handoff in fixture");
    }
    static void stopVisible()throws Exception{
        for(int mode=0;mode<4;mode++){
            AirSession s=begin();
            AirActivity p=new AirActivity(offer(s).open);check(p.open(),"handoff before stop");flush();
            AirPicture decoder=AirPicture.decoder;
            if(mode==0){locked=true;decoder.decoded();}
            else{
                decoder.decoded();check(p.touchEligible,"live before stop");
                if(mode==1)net.lost();
                if(mode==2){locked=true;screenListener.onReceive(service,new Intent(service,null).setAction(Intent.ACTION_SCREEN_OFF));}
                if(mode==3){AirPairProvider.mac=null;resolver.observer.onChange(false);}
            }
            flush();
            check(p.ended&&!p.touchEligible&&decoder.closed,"foreground teardown "+mode);
            check(p.frames==(mode==0?0:1),"no output after pre-frame lock");
            if(mode==3)check(!AirStandby.enabled(service),"revocation disables standby");
            end();
        }
        System.out.println("PASS lock before decoding, lock during display, network loss and pairing revocation");
    }
    public static void main(String[] args)throws Exception{
        dir=new File(args[0]);AirEndpoint.route=route(2);
        Field serial=AirSession.class.getDeclaredField("serial");serial.setAccessible(true);
        worker=(ExecutorService)serial.get(null);
        try{
            check(!AirStandby.enable(new Context()),"no enrollment");
            manual();lifecycle();rejected();happy();stale();changedFormat();controlProbe();stopVisible();
            ScreenChecks.run();
            System.out.println("PASS "+checks+" session assertions using production AirStandby, AirSession, AirInvite, AirClients, AirFrameQueue and AirContinuity");
        }finally{worker.shutdownNow();}
    }
}
