package local.padside.touch;
import java.net.*;
class ChecksUI {
    static int checks;
    static void check(boolean yes){checks++;if(!yes)throw new AssertionError("check "+checks);}
    static AirContinuity.Route route(int network){
        try{return new AirContinuity.Route(network,InetAddress.getByName("192.0.2.1"),InetAddress.getByName("192.0.2.2"));}
        catch(Exception x){throw new AssertionError(x);}
    }
    AirActivity page=new AirActivity();
    FrameLayout root=new FrameLayout();
    SurfaceView screen=new SurfaceView();
    Button toggle=new Button(page),settings=new Button(page),back=new Button(page);
    AirControls c=new AirControls(page,root,screen,back,toggle,settings);
    BluetoothDevice mac=new BluetoothDevice("12:34:56:78:90:AF");
    BluetoothDevice second=new BluetoothDevice("12:34:56:78:90:AC");
    AirTouchLink link;
    AirHid hid;
    ChecksUI(){
        this(false);
        c.initial(2304,1440,page.route);check(toggle.text.equals("开启触控"));
    }
    ChecksUI(boolean automatic){
        Handler.queue.clear();SystemClock.now=1;AirHid.last=null;AirTouchLink.last=null;AirTouchLink.starts=0;AlertDialog.shown=0;
        page.automatic=automatic;page.route=route(1);
        page.bt.adapter.devices.add(second);page.bt.adapter.devices.add(mac);
    }
    void begin(){toggle.click();link=AirTouchLink.last;check(link!=null&&link.started&&!link.closed);check(toggle.text.equals("取消连接"));check(AirHid.last==null);}
    void arm(){
        begin();link.e.armed(NativeTouch.host(mac));hid=AirHid.last;
        check(hid!=null&&hid.started&&!hid.active&&hid.peer==mac);screen.press();check(hid.touches==0);
    }
    void setup(boolean btFirst){
        arm();
        if(btFirst){c.connected(hid);check(!hid.active);link.e.linked();}
        else{link.e.linked();check(!hid.active);c.connected(hid);}
        check(hid.active&&link.closed&&AlertDialog.shown==0);
        check(toggle.text.equals("关闭触控"));screen.press();check(hid.touches==1);
    }
    public static void main(String[] args){
        for(boolean first:new boolean[]{true,false}){
            ChecksUI x=new ChecksUI();Handler.step(5500);
            check(x.settings.visibility==View.GONE&&x.toggle.visibility==View.GONE);x.screen.press();check(x.settings.visibility==View.VISIBLE&&x.toggle.visibility==View.VISIBLE);
            x.setup(first);
            x.link.e.failed("stale");check(x.hid.active);
            Handler.step(5600);check(x.toggle.visibility==View.GONE&&x.settings.visibility==View.GONE);
            check(x.c.reveal()&&x.toggle.visibility==View.VISIBLE&&x.settings.visibility==View.VISIBLE);
            x.settings.click();check(AlertDialog.shown==1);AlertDialog.last.negative.click(null,0);
            check(x.hid.closed&&x.toggle.text.equals("开启触控"));
        }
        System.out.println("PASS no modal, either order, no early input, compact actions and stop");
        for(int i=0;i<6;i++){
            ChecksUI x=new ChecksUI();x.begin();
            if(i==0)x.mac.bonded=false;
            if(i==1)x.mac.type=BluetoothDevice.DEVICE_TYPE_LE;
            if(i==2)x.page.bt.adapter.devices.add(new BluetoothDevice(x.mac.mac));
            if(i==3)x.page.route=route(2);
            x.link.e.armed(i==4?null:i==5?new byte[31]:NativeTouch.host(x.mac));
            check(AirHid.last==null&&x.link.closed&&AlertDialog.shown==0);
        }
        for(int i=0;i<4;i++){
            ChecksUI x=new ChecksUI();
            if(i==0)x.page.route=null;
            if(i==1)x.page.permission=-1;
            if(i==2)x.page.bt.adapter.enabled=false;
            if(i==3)x.c.initial(1440,2304,x.page.route);
            x.toggle.click();check(x.toggle.text.equals("重试触控")&&AirTouchLink.last==null&&AirHid.last==null);
        }
        System.out.println("PASS unique host, route, permissions, Bluetooth and dimensions");
        for(int i=0;i<11;i++){
            ChecksUI x=new ChecksUI();x.arm();
            if(i==0)x.toggle.click();
            if(i==1)x.c.stop();
            if(i==2)x.c.unfocused();
            if(i==3)Handler.step(51000);
            if(i==4)x.c.initial(2880,1800,x.page.route);
            if(i==5){x.page.route=null;x.c.connected(x.hid);}
            if(i==6){x.page.route=route(2);x.link.e.linked();}
            if(i==7){x.page.video=false;x.link.e.linked();}
            if(i==8){x.link.e.failed("failed");check(x.toggle.text.equals("重试触控"));}
            if(i==9){x.c.disconnected(x.hid,"gone");check(x.toggle.text.equals("重试触控"));}
            if(i==10){x.mac.bonded=false;x.link.e.linked();x.c.connected(x.hid);}
            check(x.link.closed&&x.hid.closed);x.link.e.linked();x.c.connected(x.hid);x.screen.press();
            check(!x.hid.active&&x.hid.touches==0&&AlertDialog.shown==0);
        }
        ChecksUI interrupted=new ChecksUI();interrupted.arm();interrupted.toggle.click();
        AirTouchLink old=interrupted.link;AirHid prior=interrupted.hid;
        AirHid.last=null;interrupted.arm();old.e.failed("ignored");old.e.linked();interrupted.c.connected(prior);
        check(!interrupted.hid.active&&!interrupted.hid.closed);interrupted.link.e.linked();interrupted.c.connected(interrupted.hid);
        check(interrupted.hid.active);interrupted.toggle.click();check(interrupted.hid.closed);
        System.out.println("PASS cancel, stop, focus loss, timeout, resize, route drift, stale callbacks and retry");
        for(int i=0;i<5;i++){
            ChecksUI x=new ChecksUI();x.setup(true);
            if(i==0){x.page.route=route(2);x.screen.press();}
            if(i==1){x.page.route=null;x.c.rate(60,120);}
            if(i==2){x.c.initial(1920,1080,x.page.route);}
            if(i==3){x.c.stop();x.screen.press();}
            if(i==4){x.c.disconnected(x.hid,"gone");x.screen.press();}
            check(x.hid.closed&&x.hid.touches==1);
        }
        for(int i=0;i<6;i++){
            ChecksUI x=new ChecksUI();x.setup(true);
            if(i==5){x.settings.click();CheckBox.last.setChecked(true);AlertDialog.last.positive.click(null,0);}
            x.page.video=false;check(x.c.standby(x.page.route));check(x.c.waiting());
            x.screen.press();check(x.hid.touches==1);
            Handler.step((i==1||i==5)?180001:179999);
            if(i==2)x.page.route=route(2);
            if(i==3)x.mac.bonded=false;
            x.page.video=true;x.c.initial(i==4?1920:2304,1440,x.page.route);x.screen.press();
            check(!x.c.waiting());check(x.hid.active==(i==0||i==5));check(x.hid.touches==((i==0||i==5)?2:1));
        }
        System.out.println("PASS route and size guard during touch, standby, 3-minute expiry, explicit extended wait");
        ChecksUI manual=new ChecksUI();
        manual.page.bt.adapter.devices.remove(manual.second);manual.settings.click();AlertDialog.last.choice.click(null,2);AlertDialog.last.choice.click(null,0);AlertDialog.last.positive.click(null,0);
        AirHid h=AirHid.last;check(h!=null&&!h.active&&h.peer==manual.mac&&AirTouchLink.last==null);
        manual.c.connected(h);check(AlertDialog.shown==4&&!h.active);AlertDialog.last.positive.click(null,0);check(h.active);
        System.out.println("PASS manual legacy fallback, separate confirmation. "+checks+" mocked UI checks");
    }
}
