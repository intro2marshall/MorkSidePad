package local.padside.touch;

import static local.padside.touch.SessionChecks.*;

// The real standby service, prompt and administrator run against synthetic
// power, keyguard and policy objects. No Android settings can be changed here.
final class ScreenChecks extends Context {
    private static void signal(String kind)throws Exception{
        screenListener.onReceive(service,new Intent(service,null).setAction(kind));flush();
    }
    private static AirSession asleep()throws Exception{
        AirSession s=begin();
        policy.active=true;policy.locks=Activity.wakeups=0;
        check(!AirStandby.dark(service)&&!PadScreenAdmin.enabled(service),"dark listening and lock off by default");
        AirStandby.dark(service,true);
        check(!PadScreenAdmin.enabled(service),"active policy does not opt user in");
        PadScreenAdmin.set(service,true);
        locked=off=true;
        signal(Intent.ACTION_SCREEN_OFF);
        check(NativeBridge.live==s&&nsd.records.size()==2,"preserve discovery over screen off");
        return s;
    }
    private static AirWakeActivity prompt(Intent intent)throws Exception{
        check(intent.target==AirWakeActivity.class,"only prompt while locked");
        AirWakeActivity gate=new AirWakeActivity();
        gate.event=intent;gate.onCreate(null);gate.onResume();flush();
        return gate;
    }
    private static void guards()throws Exception{
        for(int mode=0;mode<7;mode++){
            AirSession s=asleep();
            if(mode==0)s.airClient(digest(4),false);
            else s.airClient(digest(1),false);
            if(mode==1)AirPairProvider.mac=null;
            if(mode==2)AirEndpoint.route=null;
            if(mode==3)s.onDisplayPin("1234");
            if(mode==4)s.airClient(digest(1),true);
            if(mode==5){nal(s,32,1);nal(s,33,2);nal(s,34,3);nal(s,1,4);}
            else picture(s);
            if(mode==6)net.lost();
            flush();
            check(launches==0&&off&&AirPicture.decoder==null&&Activity.wakeups==0,"no untrusted wake "+mode);
            end();
        }
        AirSession s=asleep();
        offer(s);Intent old=latest;
        AirPairProvider.mac=peer(7);AirWakeActivity stale=prompt(old);
        check(stale.ended&&off&&Activity.wakeups==0,"changed pairing before actual wake");
        end();
        s=asleep();offer(s);old=latest;advance(AirInvite.WINDOW);
        check(prompt(old).ended&&off,"expired prompt cannot wake");
        end();
        s=asleep();Settings.overlays=false;
        PendingIntent notification=offer(s);
        off=locked=false;
        s.onVideoSize(1920,1200,1920,1200);
        check(!s.wakeReady(),"format change awaiting keyframe");
        check(prompt(notification.open).ended&&latest.target==AirActivity.class,"unlocked notification survives format change");
        AirActivity page=new AirActivity(latest);
        check(page.open()&&page.session==s,"claim pending next keyframe");
        picture(s);flush();
        check(AirPicture.decoder!=null&&Activity.wakeups==0,"resumed on keyframe, no auto-wake");
        page.endProjection();
        end();
        System.out.println("PASS dark standby opt-in, retained discovery and refusal of unverified, expired or changed wake requests");
    }
    private static void cast(int mode)throws Exception{
        AirSession s=asleep();
        if(mode==1)off=false;
        if(mode==2)Settings.overlays=false;
        if(mode==3)PadScreenAdmin.set(service,false);
        if(mode==4)policy.active=false;
        KeyguardManager.secure=mode!=5;
        PendingIntent notification=offer(s);
        if(mode==2){
            check(launches==0&&off&&!notification.cancelled,"notification remains when blocked");
            off=false;
        }
        AirWakeActivity gate=prompt(mode==2?notification.open:latest);
        if(KeyguardManager.secure){
            check(locked&&gate.aboveLock&&AirPicture.decoder==null&&s.route()==null,"no locked picture or input");
            check(!new AirActivity(AirTouchLink.receiver(service,AirPairProvider.mac)
                .putExtra("local.padside.touch.AIR_OFFER",notification.open.getLongExtra("local.padside.touch.AIR_OFFER",0))).open(),
                "cannot claim while locked");
            locked=false;signal(Intent.ACTION_USER_PRESENT);
        }
        check(gate.ended&&!gate.aboveLock&&latest.target==AirActivity.class&&!locked,"unlock forwards");
        check(Activity.wakeups==((mode==1||mode==2)?0:1),"already awake stays awake");
        AirActivity p=new AirActivity(latest);
        check(p.open()&&p.session==s,"handoff after unlock");flush();
        if(mode!=6)AirPicture.decoder.decoded();
        if(mode==7)p.userTookOver=true;
        if(mode==8)p.endProjection();
        if(mode==9)net.lost();
        if(mode==10){AirPairProvider.mac=null;resolver.observer.onChange(false);}
        if(mode==11)policy.active=false;
        if(mode==12)s.onConnectionReset(1);
        if(mode==13){locked=off=true;signal(Intent.ACTION_SCREEN_OFF);}
        if(mode==14)new PadScreenAdmin().onDisabled(service,new Intent(service,null));
        if(mode==15)AirPairProvider.mac=peer(5);
        if(mode!=16)AirEndpoint.route=null;
        s.onConnectionDestroy();advance(180);
        check(p.ended&&policy.locks==((mode==0||mode==5)?1:0),"lock eligibility "+mode);
        end();
    }
    static void run()throws Exception{
        guards();
        for(int i=0;i<17;i++)cast(i);
        System.out.println("PASS prompt only while locked, system unlock, notification fallback, lock opt-in and 17 normal/aborted screen lifecycles");
    }
}
