package local.padside.touch;

import android.Manifest;
import android.app.AlertDialog;
import android.bluetooth.*;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.*;
import android.net.wifi.WifiManager;
import android.util.Log;
import android.view.*;
import android.widget.*;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Locale;

// Start once on the first decoded picture. Only the verified Mac and its matching
// bonded Bluetooth host may enable touch without a separate confirmation.
final class AirControls {
    private final AirActivity page;
    private final SurfaceView screen;
    private final Button back,control,settings;
    private final TextView caption;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private AlertDialog sheet;
    private AirHid input;
    private Attempt attempt;
    private AirContinuity.Route touchRoute;
    private boolean retry,autoPending;
    private AirContinuity.Route initialRoute;
    private long autoDeadline;
    private final Runnable autoStart=this::startWhenReady;
    private boolean retain,untilExit;
    private final AirContinuity continuity=new AirContinuity();
    boolean waiting(){return continuity.waiting();}
    boolean extended(){return waiting()&&untilExit;}
    boolean stillConnected(){return waiting()&&input!=null&&input.continuous();}
    boolean standby(AirContinuity.Route route){
        if(!live||stopped||!retain||input==null||touchRoute==null||!touchRoute.same(route))return false;
        input.cancel();
        if(input==null||!continuity.hold(route,input.continuous(),width,height,SystemClock.elapsedRealtime()))return false;
        if(untilExit)continuity.keepUntilExit();
        live=false;pace=false;rate=0;immediateUntil=0;
        ui.removeCallbacks(hide);
        if(sheet!=null){sheet.dismiss();sheet=null;}
        settings.setVisibility(View.GONE);control.setVisibility(View.GONE);caption.setVisibility(View.GONE);
        releaseWifi();
        return true;
    }
    private WifiManager.WifiLock wifiLock;
    private volatile boolean pace;
    private volatile long immediateUntil;
    private boolean live,stopped,manual;
    private int width,height,selectedRate,wanted;
    private double rate;
    private final Runnable hide=this::hideControls;
    private void hideControls(){
        if(!live||stopped)return;
        caption.setVisibility(View.GONE);back.setVisibility(View.GONE);
        settings.setVisibility(View.GONE);
        control.setVisibility(View.GONE);
    }
    boolean reveal(){
        if(!live||stopped||page.checkingRoute()||!routeCurrent())return false;
        if(input!=null)input.cancel();
        if(!connecting())show(status());
        return true;
    }
    private int dp(int v){return Math.round(v*page.getResources().getDisplayMetrics().density);}
    AirControls(AirActivity page,FrameLayout root,SurfaceView screen,Button back,Button control,Button settings){
        this.page=page;this.screen=screen;this.back=back;this.control=control;this.settings=settings;
        control.setVisibility(View.GONE);settings.setVisibility(View.GONE);
        control.setFilterTouchesWhenObscured(true);
        control.setOnClickListener(v->toggleTouch());
        settings.setFilterTouchesWhenObscured(true);
        settings.setOnClickListener(v->menu());
        caption=new TextView(page);caption.setTextColor(Color.WHITE);caption.setTextSize(14);
        caption.setGravity(Gravity.CENTER);caption.setPadding(dp(16),dp(10),dp(16),dp(10));
        caption.setBackgroundColor(0xec282a30);caption.setVisibility(View.GONE);
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);
        p.topMargin=dp(18);root.addView(caption,p);
        screen.setOnTouchListener((v,e)->{
            if(page.checkingRoute()){if(input!=null)input.cancel();return true;}
            if(!live||stopped||!routeCurrent())return true;
            if(input!=null&&input.activated()){
                immediateUntil=System.nanoTime()+250_000_000L;
                return input.touch(v,e);
            }
            if(!connecting()&&e.getActionMasked()==MotionEvent.ACTION_UP)show(status());
            return true;
        });
    }
    private void requestWifi(){
        try{
            WifiManager manager=page.getApplicationContext().getSystemService(WifiManager.class);
            if(manager==null)return;
            WifiManager.WifiLock lock=manager.createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY,"padside:airplay");
            lock.setReferenceCounted(false);lock.acquire();wifiLock=lock;
            Log.i("PadSideAir","Wi-Fi latency request acquired");
        }catch(RuntimeException ignored){Log.i("PadSideAir","Using default Wi-Fi scheduling");}
    }
    private void releaseWifi(){
        if(wifiLock==null)return;
        try{
            if(wifiLock.isHeld())wifiLock.release();
            Log.i("PadSideAir","Wi-Fi latency request released");
        }catch(RuntimeException ignored){}
        wifiLock=null;
    }
    boolean pacing(){return pace&&System.nanoTime()>immediateUntil;}
    void initial(int w,int h,AirContinuity.Route route){
        if(stopped)return;
        boolean first=!live&&!waiting();
        boolean changed=live&&(width!=w||height!=h);
        if(changed)stopInput("");
        boolean wasWaiting=waiting();
        AirContinuity.Rejection rejection=wasWaiting?
            continuity.resumeResult(route,input!=null&&input.continuous(),w,h,SystemClock.elapsedRealtime()):
            AirContinuity.Rejection.NONE;
        boolean restored=wasWaiting&&rejection==AirContinuity.Rejection.NONE;
        if(wasWaiting&&!restored)stopInput("");
        if(!live)requestWifi();
        width=w;height=h;live=true;
        if(wasWaiting)Log.i("PadSideAir",restored?"retained HID ready":"retained HID rejected "+rejection.name());
        if(first&&page.automaticTouch()&&w>h&&h>0){
            initialRoute=route;
            autoPending=true;
            autoDeadline=SystemClock.elapsedRealtime()+4000;
            show("正在自动开启触控…");
            ui.postDelayed(autoStart,350);
        }else if(restored)show("已恢复触控");
        else if(wasWaiting)show(rejection.reason+"，请重新开启触控。");
        else if(changed)show("画面尺寸已变化，请重新开启触控。");
        else if(routeCurrent()&&!connecting())show(input==null?status():"已开启触控");
    }
    private void cancelPending(){
        ui.removeCallbacks(autoStart);
        autoPending=false;initialRoute=null;
    }
    // The first picture can arrive just before window focus or the verified
    // sender route. Wait briefly, without starting a second handshake.
    private void startWhenReady(){
        if(!autoPending||stopped||!live)return;
        AirContinuity.Route current=page.route();
        if(!page.automaticTouch()||page.isFinishing()||sheet!=null||
           (initialRoute!=null&&current!=null&&!initialRoute.same(current))){
            stopInput("自动触控已取消，可手动开启。");return;
        }
        if(initialRoute==null&&current!=null&&current.valid())initialRoute=current;
        if(SystemClock.elapsedRealtime()>=autoDeadline){
            failed("未能确认投屏连接，可保留画面或重试触控。");return;
        }
        if(!page.videoActive()||!page.hasWindowFocus()||current==null||!current.valid()){
            ui.postDelayed(autoStart,150);return;
        }
        cancelPending();
        beginTouch(current);
    }
    private String status(){
        Display d=screen.getDisplay();
        return width+" × "+height+(rate>0?String.format(Locale.ROOT,"    ·    接收 %.1f fps",rate):"")+
            (d==null?"":"    ·    "+Math.round(d.getRefreshRate())+" Hz");
    }
    private boolean connecting(){return autoPending||attempt!=null||(input!=null&&!input.activated());}
    private void show(String text){
        if(!live||stopped)return;
        ui.removeCallbacks(hide);
        caption.setText(text);caption.setVisibility(View.VISIBLE);
        back.setVisibility(View.VISIBLE);
        control.setVisibility(View.VISIBLE);control.setAlpha(1);
        boolean busy=connecting();
        settings.setText("设置");settings.setVisibility(busy?View.GONE:View.VISIBLE);settings.setAlpha(1);
        control.setText(busy?"取消连接":input!=null?"关闭触控":retry?"重试触控":"开启触控");
        ((GradientDrawable)control.getBackground()).setColor(busy||input!=null?0xe534373f:0xf5157bf1);
        if(!busy)ui.postDelayed(hide,retry?9000:5200);
    }
    void rate(double hz,int preferred){
        if(stopped||!live||screen.getDisplay()==null||page.checkingRoute()||!routeCurrent())return;
        rate=hz;
        int peak=maximumRate();
        wanted=preferred==120&&supports(120)?120:peak;
        selectRate(manual?peak:wanted);
        pace=!manual&&wanted==120&&hz>=53&&hz<68&&Math.abs(screen.getDisplay().getRefreshRate()-120)<1.2f;
        Log.i("PadSideAir",String.format(Locale.ROOT,"video input %.2f fps panel %.2f Hz",hz,screen.getDisplay().getRefreshRate()));
    }
    private boolean supports(int target){
        Display d=screen.getDisplay();
        if(d==null)return false;
        Display.Mode active=d.getMode();
        for(Display.Mode m:d.getSupportedModes())if(m.getPhysicalWidth()==active.getPhysicalWidth()&&
            m.getPhysicalHeight()==active.getPhysicalHeight()&&Math.abs(m.getRefreshRate()-target)<1.2f)return true;
        return false;
    }
    private int maximumRate(){
        Display d=screen.getDisplay();
        if(d==null)return 60;
        Display.Mode active=d.getMode();
        int peak=Math.round(active.getRefreshRate());
        for(Display.Mode m:d.getSupportedModes())if(m.getPhysicalWidth()==active.getPhysicalWidth()&&
            m.getPhysicalHeight()==active.getPhysicalHeight())peak=Math.max(peak,Math.round(m.getRefreshRate()));
        return peak;
    }
    private void selectRate(int target){
        if(stopped||!live||screen.getDisplay()==null||selectedRate==target)return;
        Display d=screen.getDisplay();
        Display.Mode mode=d.getMode();
        for(Display.Mode m:d.getSupportedModes()){
            if(m.getPhysicalWidth()!=mode.getPhysicalWidth()||m.getPhysicalHeight()!=mode.getPhysicalHeight()||
                Math.abs(m.getRefreshRate()-target)>1.2f)continue;
            try{
                screen.getHolder().getSurface().setFrameRate(m.getRefreshRate(),Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,Surface.CHANGE_FRAME_RATE_ALWAYS);
                WindowManager.LayoutParams p=page.getWindow().getAttributes();
                p.preferredRefreshRate=m.getRefreshRate();p.preferredDisplayModeId=m.getModeId();
                page.getWindow().setAttributes(p);selectedRate=target;
            }catch(RuntimeException ignored){}
            return;
        }
    }
    private boolean routeCurrent(){
        if(touchRoute==null||touchRoute.same(page.route()))return true;
        stopInput("投屏设备已改变，请重新开启触控。");
        return false;
    }
    private void toggleTouch(){
        if(!live||stopped||!page.videoActive()||!page.hasWindowFocus())return;
        if(connecting()){stopInput("已取消连接");return;}
        if(input!=null){stopInput("已关闭触控，继续显示画面。");return;}
        beginTouch(page.route());
    }
    private void beginTouch(AirContinuity.Route route){
        if(stopped||!live||connecting()||input!=null)return;
        retry=false;
        if(route==null||!route.valid()||!route.same(page.route())){failed("无法确认投屏的 Mac，请重新投屏后重试。");return;}
        if(width<=height||height<=0){failed("请将平板设为横向扩展显示器。");return;}
        try{
            if(page.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)!=PackageManager.PERMISSION_GRANTED){
                failed("请在平板「设置 → 应用 → MorkSidePad → 权限」允许附近设备。");return;
            }
            BluetoothManager manager=page.getSystemService(BluetoothManager.class);
            BluetoothAdapter adapter=manager==null?null:manager.getAdapter();
            if(adapter==null||!adapter.isEnabled()){failed("请开启平板和 Mac 的蓝牙。");return;}
            touchRoute=route;
            attempt=new Attempt(adapter,route);
            show("正在查找投屏的 Mac…");
            attempt.start();
        }catch(RuntimeException e){failed("连接未能启动，请检查蓝牙和附近设备权限。");}
    }
    private static boolean computer(BluetoothDevice d){
        BluetoothClass c=d.getBluetoothClass();
        return (c==null||c.getMajorDeviceClass()==BluetoothClass.Device.Major.COMPUTER||
            c.getMajorDeviceClass()==BluetoothClass.Device.Major.UNCATEGORIZED)&&
            d.getType()!=BluetoothDevice.DEVICE_TYPE_LE&&d.getBondState()==BluetoothDevice.BOND_BONDED;
    }
    // Never treat a Bluetooth connection alone as approval. The HID callback
    // and the Mac's display confirmation may arrive in either order.
    private final class Attempt implements AirTouchLink.Events {
        private final BluetoothAdapter adapter;
        private final AirTouchLink link;
        private boolean bluetoothReady,displayReady;
        private final Runnable deadline=()->failed("连接超时，请重试。");
        Attempt(BluetoothAdapter adapter,AirContinuity.Route route){
            this.adapter=adapter;
            link=new AirTouchLink(page,route,this);
        }
        void start(){ui.postDelayed(deadline,50_000L);link.start();}
        void close(){ui.removeCallbacks(deadline);link.close();}
        private boolean current(){
            if(attempt!=this||stopped||!live)return false;
            if(!page.videoActive()||!page.hasWindowFocus()){
                stopInput("已离开投屏画面，请重新开启触控。");return false;
            }
            return routeCurrent();
        }
        @Override public void armed(byte[] host){
            if(!current())return;
            if(input!=null||host==null||host.length!=32){failed("无法确认这台 Mac 的蓝牙，请重试。");return;}
            try{
                BluetoothDevice match=null;
                for(BluetoothDevice d:adapter.getBondedDevices()){
                    if(!computer(d)||!MessageDigest.isEqual(host,NativeTouch.host(d)))continue;
                    if(match!=null){failed("无法确认唯一的蓝牙设备，请检查配对。");return;}
                    match=d;
                }
                if(match==null){failed("请先在系统蓝牙设置中配对平板和正在投屏的 Mac。");return;}
                if(!current())return;
                input=new AirHid(page,adapter,match);
                show("正在连接 Mac 的蓝牙…");input.start();
            }catch(RuntimeException e){failed("无法连接蓝牙，请检查配对和附近设备权限。");}
        }
        @Override public void linked(){
            if(!current())return;
            if(input==null){failed("连接状态已改变，请重试。");return;}
            displayReady=true;complete();
        }
        void connected(){
            if(!current())return;
            bluetoothReady=true;complete();
        }
        private void complete(){
            if(!displayReady||!bluetoothReady){
                show(bluetoothReady?"正在确认触控屏幕…":"正在等待蓝牙连接…");return;
            }
            if(!current())return;
            attempt=null;close();activate(input,true,false);
        }
        @Override public void failed(String text){
            if(attempt==this)AirControls.this.failed(text);
        }
    }
    private void failed(String text){stopInput(text,true);}
    private void display(AlertDialog.Builder b){
        if(!live||stopped||page.isFinishing())return;
        if(sheet!=null)sheet.dismiss();
        AlertDialog a=b.create();sheet=a;
        a.setOnDismissListener(v->{if(sheet==a)sheet=null;});
        a.show();
        if(a.getWindow()!=null)a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
    }
    private CheckBox waitOption(){
        CheckBox box=new CheckBox(page);
        box.setText("等到退出接收页（等待时屏幕调暗）");
        box.setTextSize(15);box.setPadding(dp(10),dp(10),dp(14),dp(10));
        box.setChecked(untilExit);
        box.setFilterTouchesWhenObscured(true);
        return box;
    }
    private String refreshLabel(){
        return manual?"屏幕刷新率    ·    "+maximumRate()+" Hz，点按改为自动":
            "屏幕刷新率    ·    自动，点按改为 "+maximumRate()+" Hz";
    }
    private void toggleRefresh(){
        manual=!manual;pace=false;selectRate(manual||wanted==0?maximumRate():wanted);
        show(manual?"已请求 "+maximumRate()+" Hz，内容帧率由 Mac 决定。":"已恢复自动刷新率");
    }
    private void menu(){
        if(stopped||!live||connecting()||!routeCurrent())return;
        if(input!=null){
            input.cancel();
            if(input==null)return;
            String text=retain?"同一台 Mac 断开投屏后，默认保留蓝牙 3 分钟。离开此页、锁屏或蓝牙断开后需重新开启触控。":
                "本次结束投屏时会断开触控。";
            CheckBox wait=waitOption();
            AlertDialog.Builder menu=new AlertDialog.Builder(page).setTitle("AirPlay 设置").setMessage(text+"\n\n"+status());
            LinearLayout options=new LinearLayout(page);options.setOrientation(LinearLayout.VERTICAL);
            if(retain)options.addView(wait);
            Button refresh=new Button(page);refresh.setAllCaps(false);refresh.setText(refreshLabel());
            refresh.setOnClickListener(v->{toggleRefresh();refresh.setText(refreshLabel());});
            options.addView(refresh);menu.setView(options);
            display(menu.setPositiveButton("完成",(d,i)->{if(retain)untilExit=wait.isChecked();})
                .setNeutralButton("结束接收",(d,i)->page.finish())
                .setNegativeButton("关闭触控",(d,i)->stopInput("已关闭触控，继续显示画面。")));
            return;
        }
        display(new AlertDialog.Builder(page).setTitle("AirPlay    ·    "+status())
            .setItems(new String[]{refreshLabel(),"如何开启触控","手动关联    ·    需要在 Mac 上运行辅助命令"},
                (d,i)->{
                    if(i==0)toggleRefresh();
                    else if(i==2)choose();
                    else explain("如何开启触控",
                        "在 macOS 27 或以上版本打开新版 MorkSidePad，先用蓝牙配对 Mac 和平板。\n\n"+
                        "如果还没有配对，请返回首页选择「添加电脑」，通过 Wi-Fi 或 USB 配对。\n\n"+
                        "如需投屏时自动启动 Mac 上的 MorkSidePad，请在 Mac 的「连接」页开启「AirPlay 后台唤醒」。\n\n将平板用作横向扩展显示器。接收页默认开启自动触控，也可以手动点「开启触控」。");
                }).setNegativeButton("取消",null));
    }
    private void explain(String title,String message){
        display(new AlertDialog.Builder(page).setTitle(title).setMessage(message).setPositiveButton("知道了",null));
    }
    private void choose(){
        if(stopped||!live||attempt!=null||input!=null)return;
        try{
            if(page.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)!=PackageManager.PERMISSION_GRANTED){
                explain("需要附近设备权限","请在平板「设置 → 应用 → MorkSidePad → 权限」允许附近设备，再回来连接。");return;
            }
            BluetoothManager manager=page.getSystemService(BluetoothManager.class);
            BluetoothAdapter adapter=manager==null?null:manager.getAdapter();
            if(adapter==null||!adapter.isEnabled()){explain("蓝牙未开启","请打开平板和 Mac 的蓝牙。");return;}
            ArrayList<BluetoothDevice> peers=new ArrayList<>();
            ArrayList<String> names=new ArrayList<>();
            for(BluetoothDevice d:adapter.getBondedDevices()){
                if(!computer(d))continue;
                String name=d.getName();
                if(name==null||name.trim().isEmpty())continue;
                peers.add(d);names.add(name);
            }
            if(peers.isEmpty()){explain("请先配对 Mac","在 Mac 上打开「系统设置 → 蓝牙」，再到平板蓝牙设置配对。完成后重新进入 AirPlay。");return;}
            display(new AlertDialog.Builder(page).setTitle("选择当前投屏的 Mac")
                .setItems(names.toArray(new String[0]),(d,i)->{
                    if(java.util.Collections.frequency(names,names.get(i))!=1){
                        explain("有重名电脑","请先区分两台电脑的蓝牙名称。");return;
                    }
                    String message="请在投屏的 Mac 上双击 AirPlayTouch.command，60 秒内点「连接」。仅支持 macOS 27 及以上的横向扩展副屏。";
                    display(new AlertDialog.Builder(page).setTitle(names.get(i)).setMessage(message)
                        .setPositiveButton("连接",(a,b)->start(adapter,peers.get(i))).setNegativeButton("取消",null));
                }).setNegativeButton("取消",null));
        }catch(RuntimeException e){explain("无法读取配对列表","请检查蓝牙和附近设备权限。");}
    }
    private void start(BluetoothAdapter adapter,BluetoothDevice peer){
        if(!live||stopped||attempt!=null||input!=null||!page.videoActive())return;
        retry=false;touchRoute=page.route();
        input=new AirHid(page,adapter,peer);
        show("正在连接所选的蓝牙设备…");input.start();
    }
    boolean receiving(AirHid h){return (live||waiting())&&!stopped&&input==h;}
    void connected(AirHid h){
        if(!receiving(h)||!live||!page.videoActive()||!routeCurrent())return;
        Log.i("PadSideAir","digitizer connected, waiting for binding");
        if(attempt!=null){attempt.connected();return;}
        show("请查看 Mac 上的显示器关联结果。");
        boolean available=touchRoute!=null&&!page.fromStandby();
        CheckBox wait=waitOption();
        AlertDialog.Builder dialog=new AlertDialog.Builder(page).setTitle("确认直触屏幕")
            .setMessage("请先确认 Mac 显示「已关联 MorkSidePad 扩展屏」。"+
                (available?"\n\n选择「允许重连」后，默认等 3 分钟。同一台 Mac 可恢复直触。请保持蓝牙在线，离开此页或锁屏会断开。":page.fromStandby()?"\n\n结束本次投屏后，接收页会自动关闭。":"未识别到唯一的投屏连接，仅支持本次直触。"))
            .setPositiveButton(available?"允许重连":"已关联，启用直触",(d,i)->activate(h,available,wait.isChecked()));
        if(available)dialog.setView(wait).setNeutralButton("仅本次",(d,i)->activate(h,false,false));
        display(dialog
            .setNegativeButton("断开",(d,i)->stopInput("已取消系统直触。"))
            .setOnCancelListener(d->stopInput("已取消系统直触。")));
    }
    private void activate(AirHid h,boolean reconnect,boolean keep){
        if(h==null||!receiving(h)||!live||!page.videoActive()||!routeCurrent())return;
        h.enable();
        if(!h.activated()){failed("蓝牙连接已改变，请重试。");return;}
        retain=reconnect&&!page.fromStandby();untilExit=retain&&keep;
        show(untilExit?"已开启触控    ·    重连等到退出接收页":retain?"已开启触控    ·    可在 3 分钟内重连":"已开启触控");
    }
    void unfocused(){
        if(autoPending||attempt!=null)stopInput("已取消连接，请重新开启触控。");
        else if(input!=null)input.cancel();
    }
    void disconnected(AirHid h,String reason){
        if(input!=h)return;
        boolean paused=waiting();
        stopInput(reason,attempt!=null);
        if(paused)page.retentionLost();
    }
    private void stopInput(String reason){stopInput(reason,false);}
    private void stopInput(String reason,boolean offerRetry){
        cancelPending();
        retry=offerRetry;retain=untilExit=false;continuity.clear();touchRoute=null;
        Attempt pending=attempt;attempt=null;
        if(pending!=null)pending.close();
        AirHid before=input;input=null;
        if(before!=null)before.close();
        if(sheet!=null){sheet.dismiss();sheet=null;}
        if(before!=null)Log.i("PadSideAir","Bluetooth input stopped");
        if(!stopped)show(reason);
    }
    void stop(){
        stopped=true;live=false;pace=false;releaseWifi();
        ui.removeCallbacksAndMessages(null);stopInput("");
        settings.setVisibility(View.GONE);control.setVisibility(View.GONE);caption.setVisibility(View.GONE);
    }
}
