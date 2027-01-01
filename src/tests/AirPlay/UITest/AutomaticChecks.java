package local.padside.touch;

// Video arrival, focus, transport readiness and Bluetooth events run on
// independent clocks. Advance the foreground queue without sleeping.
final class AutomaticChecks extends ChecksUI {
    AutomaticChecks(){super(true);}
    void frame(){c.initial(2304,1440,page.route);}
    void idle(){
        check(AirTouchLink.starts==0&&AirTouchLink.last==null);
        check(AirHid.last==null);
    }
    void pending(){
        check(toggle.visibility==View.VISIBLE&&toggle.text.equals("取消连接"));
        check(settings.visibility==View.GONE&&AlertDialog.shown==0);
    }
    void opened(){
        link=AirTouchLink.last;
        check(AirTouchLink.starts==1&&link!=null&&link.started&&!link.closed);
        check(link.route.same(page.route)&&AirHid.last==null);
        pending();
    }
    void start(){
        frame();pending();Handler.step(200);frame();Handler.step(149);idle();Handler.step(1);opened();
    }
    void complete(boolean bluetoothFirst){
        link.e.armed(NativeTouch.host(mac));hid=AirHid.last;
        check(hid!=null&&hid.peer==mac&&hid.started&&!hid.active);
        if(bluetoothFirst)c.connected(hid);else link.e.linked();
        screen.press();check(!hid.active&&hid.touches==0);pending();
        if(bluetoothFirst)link.e.linked();else c.connected(hid);
        check(hid.active&&link.closed&&AlertDialog.shown==0);
        check(toggle.text.equals("关闭触控"));screen.press();check(hid.touches==1);
    }
    static void firstFrame(){
        for(boolean btFirst:new boolean[]{true,false}){
            AutomaticChecks x=new AutomaticChecks();
            Handler.step(6000);x.idle();
            x.start();x.frame();Handler.step(500);x.opened();
            x.complete(btFirst);
            x.frame();Handler.step(1000);check(AirTouchLink.starts==1&&x.hid.active);
            x.toggle.click();x.frame();Handler.step(6000);
            check(AirTouchLink.starts==1&&x.hid.closed);
        }
        ChecksUI manual=new ChecksUI();
        Handler.step(6000);check(AirTouchLink.starts==0&&AirHid.last==null);
        check(manual.toggle.visibility==View.GONE&&manual.c.reveal());
        manual.begin();Handler.step(6000);check(AirTouchLink.starts==1&&!manual.link.closed);
        AutomaticChecks portrait=new AutomaticChecks();
        portrait.c.initial(1440,2304,portrait.page.route);Handler.step(5000);portrait.idle();
        portrait.frame();Handler.step(5000);portrait.idle();
        System.out.println("PASS verified first frame, stability delay, either confirmation order, single attempt and manual fallback");
    }
    static void readiness(){
        for(int kind=0;kind<3;kind++){
            AutomaticChecks x=new AutomaticChecks();
            if(kind==0)x.page.focus=false;
            if(kind==1)x.page.route=null;
            if(kind==2)x.page.video=false;
            x.frame();Handler.step(499);x.idle();x.pending();
            x.page.focus=x.page.video=true;x.page.route=route(1);
            Handler.step(1);x.opened();
        }
        for(int kind=0;kind<3;kind++){
            AutomaticChecks x=new AutomaticChecks();
            if(kind==0)x.page.focus=false;
            if(kind==1)x.page.route=null;
            if(kind==2)x.page.video=false;
            x.frame();Handler.step(4300);x.idle();
            x.page.focus=x.page.video=true;x.page.route=route(1);
            x.frame();Handler.step(6000);x.idle();
            if(x.toggle.visibility==View.GONE)check(x.c.reveal());
            check(x.toggle.visibility==View.VISIBLE&&!x.toggle.text.equals("取消连接"));
            x.begin();check(AirTouchLink.starts==1);
        }
        System.out.println("PASS late focus, late route, video readiness, 150 ms polling, bounded wait and manual recovery");
    }
    static void cancellation(){
        for(int kind=0;kind<7;kind++){
            AutomaticChecks x=new AutomaticChecks();
            x.frame();Handler.step(349);
            if(kind==0)x.toggle.click();
            if(kind==1)x.c.stop();
            if(kind==2)x.c.unfocused();
            if(kind==3)x.c.initial(1920,1080,x.page.route);
            if(kind==4)x.page.route=route(2);
            if(kind==5)x.page.automatic=false;
            if(kind==6)x.page.finish();
            Handler.step(5000);x.frame();Handler.step(5000);x.idle();
            if(kind!=1){
                if(x.toggle.visibility==View.GONE)check(x.c.reveal());
                check(x.toggle.visibility==View.VISIBLE&&!x.toggle.text.equals("取消连接"));
            }
        }
        AutomaticChecks drifted=new AutomaticChecks();
        drifted.frame();drifted.page.route=null;Handler.step(500);drifted.pending();
        drifted.page.route=route(2);Handler.step(150);drifted.idle();
        check(drifted.toggle.text.equals("开启触控"));
        AutomaticChecks cancelled=new AutomaticChecks();
        cancelled.frame();cancelled.toggle.click();cancelled.settings.click();
        Handler.step(5000);cancelled.idle();check(AlertDialog.shown==1);
        AutomaticChecks early=new AutomaticChecks();
        early.frame();early.toggle.click();early.begin();Handler.step(5000);early.opened();
        early.toggle.click();early.frame();Handler.step(5000);
        check(AirTouchLink.starts==1&&early.link.closed);
        AutomaticChecks connecting=new AutomaticChecks();
        connecting.start();connecting.toggle.click();connecting.link.e.armed(NativeTouch.host(connecting.mac));
        connecting.link.e.linked();connecting.frame();Handler.step(8000);
        check(connecting.link.closed&&AirHid.last==null&&AirTouchLink.starts==1);
        System.out.println("PASS cancel before and after discovery, focus loss, shutdown, settings, size and route change");
    }
    static void failure(){
        AutomaticChecks x=new AutomaticChecks();
        x.start();AirTouchLink previous=x.link;previous.e.failed("unavailable");
        check(previous.closed&&x.toggle.text.equals("重试触控"));
        Handler.step(6000);check(AirTouchLink.starts==1&&AlertDialog.shown==0);
        x.begin();check(AirTouchLink.starts==2);
        previous.e.armed(NativeTouch.host(x.mac));previous.e.linked();previous.e.failed("stale");
        check(AirHid.last==null&&!x.link.closed);x.complete(false);
        AutomaticChecks wrong=new AutomaticChecks();
        wrong.start();wrong.link.e.armed(new byte[32]);Handler.step(6000);
        check(wrong.link.closed&&AirHid.last==null&&AirTouchLink.starts==1);
        for(int kind=0;kind<2;kind++){
            AutomaticChecks unavailable=new AutomaticChecks();
            if(kind==0)unavailable.page.permission=-1;else unavailable.page.bt.adapter.enabled=false;
            unavailable.frame();Handler.step(5000);unavailable.idle();
            unavailable.page.permission=0;unavailable.page.bt.adapter.enabled=true;unavailable.begin();
        }
        System.out.println("PASS failed attempt, explicit retry, stale callbacks, host mismatch, permission and Bluetooth safeguards");
    }
    static void retention(){
        for(int kind=0;kind<4;kind++){
            AutomaticChecks x=new AutomaticChecks();
            x.start();x.complete(true);x.page.video=false;
            check(x.c.standby(x.page.route));Handler.step(kind==1?180001:179999);
            if(kind==2)x.page.route=route(2);
            x.page.video=true;
            if(kind==3)x.c.initial(1920,1080,x.page.route);else x.frame();
            Handler.step(6000);x.screen.press();
            check(x.hid.active==(kind==0));check(x.hid.touches==(kind==0?2:1));
            check(AirTouchLink.starts==1);
        }
        System.out.println("PASS resume existing HID only on unchanged route, dimensions and unexpired session");
    }
    static void standbyPage(){
        AutomaticChecks x=new AutomaticChecks();
        x.page.autoPage=true;x.start();x.complete(false);
        x.page.checking=true;
        AirContinuity.Route route=x.page.route;x.page.route=null;
        x.screen.press();x.c.rate(60,120);
        check(x.hid.touches==1&&x.hid.active&&!x.hid.closed);
        x.page.route=route;x.page.checking=false;
        x.screen.press();check(x.hid.touches==2&&x.hid.active);
        check(!x.c.standby(route));
        x.c.stop();check(x.hid.closed);
        System.out.println("PASS background handoff, suspend on uncertain route, resume on confirmation, no retained input after closing");
    }
    public static void main(String[] args){
        firstFrame();readiness();cancellation();failure();retention();standbyPage();
        System.out.println("PASS "+checks+" automatic UI checks");
    }
}
