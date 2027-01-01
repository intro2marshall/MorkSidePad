package local.padside.touch;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.*;
import android.widget.*;
import java.io.BufferedReader;
import java.io.InputStreamReader;

// Only this private, visible page can decode to a secure Surface or send
// touches. An optional service may hand off a previously paired stream.
public final class AirActivity extends Activity implements SurfaceHolder.Callback,AirPicture.Events {
    private static final String TAG="PadSideAir";
    private final Handler ui=new Handler(Looper.getMainLooper());
    private final Runnable timeout=()->{if(!this.video)fail("等待连接已超时。返回后可再次开启。");};
    private AirControls controls;
    private AirSession session;
    private SurfaceView screen;
    private FrameLayout root;
    private LinearLayout details;
    private ScrollView waiting;
    private ProjectionLease lease;
    private TextView heading,help,code;
    private CheckBox automatic;
    boolean fromStandby(){return AirStandby.automatic(this);}
    boolean checkingRoute(){return session!=null&&session.checkingRoute();}
    boolean automaticTouch(){return automatic!=null&&automatic.isChecked();}
    private Button back,licenses,forget;
    private android.app.AlertDialog confirmation;
    private boolean foreground,video,finished,challenge,restarting;
    private boolean woke,focused;
    void markWoken(){woke=true;}
    boolean canReturnToSleep(){
        return woke&&video&&foreground&&!finished&&!isFinishing()&&!isDestroyed()&&hasWindowFocus()&&
            !isInMultiWindowMode()&&!isInPictureInPictureMode();
    }
    private final Runnable expiry=()->{
        if(!finished&&controls.waiting())fail("重连等待已结束，蓝牙直触已断开。");
    };
    private final Runnable checkWaiting=new Runnable(){
        @Override public void run(){
            if(finished||!foreground||!controls.waiting())return;
            if(!controls.stillConnected()){retentionLost();return;}
            if(controls.extended()&&!challenge)dim(true);
            ui.postDelayed(this,20_000L);
        }
    };
    private void dim(boolean lower){
        Window window=getWindow();
        WindowManager.LayoutParams layout=window.getAttributes();
        float target=lower?.05f:WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE;
        if(layout.screenBrightness==target)return;
        layout.screenBrightness=target;window.setAttributes(layout);
    }
    private void wakeWaiting(){
        if(finished||!controls.extended())return;
        dim(false);
        ui.removeCallbacks(checkWaiting);
        ui.postDelayed(checkWaiting,20_000L);
    }
    private int dp(int v){return Math.round(v*getResources().getDisplayMetrics().density);}
    private TextView label(String text,int size,int color,boolean bold){
        TextView t=new TextView(this);t.setText(text);t.setTextSize(size);t.setTextColor(color);
        t.setGravity(Gravity.CENTER);t.setLineSpacing(dp(3),1.08f);
        t.setTypeface(Typeface.create(bold?"sans-serif-medium":"sans-serif",Typeface.NORMAL));
        t.setPadding(dp(12),dp(6),dp(12),dp(6));
        t.setSaveEnabled(false);details.addView(t);return t;
    }
    private Button pill(String s){
        Button b=new Button(this);b.setAllCaps(false);b.setText(s);b.setTextColor(Color.WHITE);b.setTextSize(14);
        b.setPadding(dp(19),0,dp(19),0);
        b.setLetterSpacing(0);b.setStateListAnimator(null);
        b.setBackground(TabletStyle.round(this,0xed34373f,TabletStyle.BORDER,24));
        return b;
    }
    private Button button(String s,int gravity){
        Button b=pill(s);
        FrameLayout.LayoutParams pos=new FrameLayout.LayoutParams(-2,dp(48),gravity|Gravity.BOTTOM);
        pos.setMargins(dp(26),0,dp(26),dp(24));root.addView(b,pos);return b;
    }
    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);
        Window win=getWindow();
        win.setDecorFitsSystemWindows(false);
        win.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON|WindowManager.LayoutParams.FLAG_SECURE);
        lease=new ProjectionLease(getNoBackupFilesDir());
        root=new FrameLayout(this);root.setBackgroundColor(TabletStyle.BG);
        screen=new SurfaceView(this);screen.setSecure(true);
        root.addView(screen,new FrameLayout.LayoutParams(-1,-1,Gravity.CENTER));
        waiting=new ScrollView(this);
        waiting.setFillViewport(true);
        waiting.setBackgroundColor(TabletStyle.BG);
        details=new LinearLayout(this);details.setGravity(Gravity.CENTER);
        details.setOrientation(LinearLayout.VERTICAL);details.setPadding(dp(24),dp(20),dp(24),dp(86));
        waiting.addView(details,new ScrollView.LayoutParams(-1,-2));
        root.addView(waiting,new FrameLayout.LayoutParams(-1,-1));
        TabletArt icon=new TabletArt(this,TabletArt.Kind.MARK,TabletStyle.TEXT);
        LinearLayout.LayoutParams mark=new LinearLayout.LayoutParams(dp(128),dp(64));
        mark.bottomMargin=dp(16);details.addView(icon,mark);
        label("MorkSidePad   ·   接收 AirPlay",17,TabletStyle.LINK,true);
        heading=label("正在开启接收…",28,TabletStyle.TEXT,true);
        heading.setAccessibilityHeading(true);
        code=label("",40,Color.WHITE,true);code.setLetterSpacing(.16f);code.setVisibility(View.GONE);
        help=label("请让 Mac 和平板连接同一 Wi-Fi",17,TabletStyle.MUTED,false);
        if(AirTouchLink.paired(getIntent())){
            android.content.SharedPreferences prefs=getSharedPreferences("air-touch-settings",MODE_PRIVATE);
            automatic=new CheckBox(this);
            automatic.setText("连接已配对的 Mac 时自动开启触控");
            automatic.setTextColor(TabletStyle.TEXT);automatic.setTextSize(15);
            automatic.setMinHeight(dp(48));automatic.setFilterTouchesWhenObscured(true);
            automatic.setSaveEnabled(false);
            automatic.setChecked(prefs.getBoolean("automatic",true));
            automatic.setOnCheckedChangeListener((v,enabled)->prefs.edit().putBoolean("automatic",enabled).apply());
            details.addView(automatic,new LinearLayout.LayoutParams(-2,-2));
        }else{
            label("Mac 免安装时可接收画面。自动触控需先完成 MorkSidePad 配对和蓝牙验证。",14,TabletStyle.MUTED,false);
        }
        back=button(AirStandby.automatic(this)?"结束投屏":"返回",Gravity.START);back.setOnClickListener(v->finish());
        licenses=button("开源许可",Gravity.END);licenses.setOnClickListener(v->notices());
        forget=pill("忘记 AirPlay 设备");
        LinearLayout.LayoutParams forgetPosition=new LinearLayout.LayoutParams(-2,dp(48));
        forgetPosition.topMargin=dp(12);details.addView(forget,forgetPosition);
        forget.setVisibility(View.GONE);forget.setFilterTouchesWhenObscured(true);
        forget.setOnClickListener(v->confirmForget());
        LinearLayout actions=new LinearLayout(this);
        Button settings=pill("设置"),touch=pill("开启触控");
        settings.setMinWidth(0);settings.setMinimumWidth(dp(64));
        actions.addView(settings,new LinearLayout.LayoutParams(-2,-1));
        LinearLayout.LayoutParams primary=new LinearLayout.LayoutParams(-2,-1);
        primary.setMarginStart(dp(10));actions.addView(touch,primary);
        FrameLayout.LayoutParams pos=new FrameLayout.LayoutParams(-2,dp(48),Gravity.BOTTOM|Gravity.END);
        pos.setMargins(dp(26),0,dp(26),dp(24));root.addView(actions,pos);
        controls=new AirControls(this,root,screen,back,touch,settings);
        details.setOnClickListener(v->wakeWaiting());
        screen.getHolder().addCallback(this);
        setContentView(root);
    }
    private void confirmForget(){
        if(video||challenge||finished||session==null||!session.remembers()||controls.waiting())return;
        confirmation=new android.app.AlertDialog.Builder(this).setTitle("忘记所有 AirPlay 设备？")
            .setMessage("下次投屏需重新输入配对码。不会删除系统蓝牙配对，也不影响 MorkSidePad 的 USB 和无线连接。")
            .setNegativeButton("取消",null)
            .setPositiveButton("忘记设备",(d,i)->{
                if(video||challenge||finished||session==null||controls.waiting())return;
                AirSession target=session;session=null;
                stop();heading.setText("正在清除 AirPlay 配对…");help.setText("");
                target.close(true);
            }).create();
        confirmation.show();
        confirmation.getButton(android.app.AlertDialog.BUTTON_POSITIVE).setFilterTouchesWhenObscured(true);
    }
    private void hideForget(){
        forget.setVisibility(View.GONE);
        if(confirmation!=null){confirmation.dismiss();confirmation=null;}
    }
    void forgotten(boolean success){
        if(success)AirStandby.disable(this);
        if(!foreground||isFinishing())return;
        heading.setText(success?"已忘记 AirPlay 设备":"未能清除配对记录");
        help.setText(success?"返回后重新打开接收页即可再次配对。":"接收已停止，请稍后重试。");
    }
    void unsaved(){
        if(foreground&&!finished)Toast.makeText(this,"此设备未能保存，下次投屏可能需要重新配对。",Toast.LENGTH_LONG).show();
    }
    private void notices(){
        if(video||challenge)return;
        StringBuilder s=new StringBuilder();
        try{
            for(String name:new String[]{"NOTICES.txt","COPYING","THIRD_PARTY.txt"}){
                try(BufferedReader in=new BufferedReader(new InputStreamReader(getAssets().open("airplay/"+name),"UTF-8"))){
                    String line;while((line=in.readLine())!=null)s.append(line).append('\n');
                }
            }
            new android.app.AlertDialog.Builder(this).setTitle("开源许可").setMessage(s).setPositiveButton("关闭",null).show();
        }catch(Exception ignored){}
    }
    @Override public void onResume(){
        super.onResume();foreground=true;
        WindowInsetsController bars=getWindow().getInsetsController();
        if(bars!=null){bars.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);bars.hide(WindowInsets.Type.systemBars());}
        begin();
    }
    private void begin(){
        Surface s=screen.getHolder().getSurface();
        if(!foreground||finished||restarting||session!=null||s==null||!s.isValid())return;
        if(!AirStandby.unlocked(this)){endProjection();return;}
        if(!lease.enter()){fail("另一台电脑正在使用副屏，请先断开当前连接。");return;}
        PanelProfile panel=DisplayCaps.panel(DisplayCaps.current(this));
        if(panel!=null)DisplayCaps.request(getWindow(),DisplayCaps.current(this),s,panel.fps);
        session=AirStandby.open(this,s);
        if(session==null){endProjection();return;}
        AirPairProvider.airStarted(this);
        ui.postDelayed(timeout,AirStandby.automatic(this)?12000:180000);
    }
    void ready(String name){
        if(finished||challenge||video)return;
        heading.setText(name);
        forget.setVisibility(!controls.waiting()&&session!=null&&session.remembers()?View.VISIBLE:View.GONE);
        help.setText(controls.extended()?"保持蓝牙连接，等到退出此页。轻点可点亮屏幕。\n从同一台 Mac 重新选择此扩展屏即可恢复触控。":
                controls.waiting()?"已暂停触控。3 分钟内从同一台 Mac 重新选择此扩展屏。":
                "在 Mac 的「控制中心 → 屏幕镜像」选择上方设备\n连接后选择「用作扩展显示器」。使用返回键调出控制。");
        Log.i(TAG,"discovery ready");
    }
    void pair(String pin){
        if(finished||video)return;
        hideForget();challenge=true;wakeWaiting();
        heading.setText("在 Mac 上输入配对码");
        code.setText(pin);code.setVisibility(View.VISIBLE);
        help.setText("仅为你正在连接的 Mac 输码。配对成功后，平板将记住此设备。");
        licenses.setVisibility(View.GONE);
        Log.i(TAG,"pairing requested");
    }
    private void clearCode(){code.setText("");code.setVisibility(View.GONE);challenge=false;}
    @Override public void frame(int w,int h,boolean hevc){
        if(finished||!foreground||w<=0||h<=0)return;
        ui.removeCallbacks(timeout);ui.removeCallbacks(expiry);ui.removeCallbacks(checkWaiting);
        dim(false);clearCode();
        hideForget();video=true;waiting.setVisibility(View.GONE);
        licenses.setVisibility(View.GONE);
        int sw=root.getWidth(),sh=root.getHeight();
        if(sw>0&&sh>0){
            double ratio=Math.min((double)sw/w,(double)sh/h);
            screen.setLayoutParams(new FrameLayout.LayoutParams(Math.max(1,(int)Math.round(w*ratio)),Math.max(1,(int)Math.round(h*ratio)),Gravity.CENTER));
        }
        root.setBackgroundColor(Color.BLACK);
        controls.initial(w,h,route());
        Log.i(TAG,"decoded "+w+"x"+h+" "+(hevc?"HEVC":"AVC"));
    }
    @Override public void inputRate(double fps,int preferred){if(!finished&&foreground&&video)controls.rate(fps,preferred);}
    AirContinuity.Route route(){return session==null?null:session.route();}
    boolean videoActive(){return foreground&&!finished&&video&&!restarting&&AirStandby.unlocked(this);}
    boolean receiving(AirHid h){return !finished&&foreground&&controls.receiving(h);}
    void connected(AirHid h){if(receiving(h))controls.connected(h);}
    void disconnected(AirHid h,String why){controls.disconnected(h,why);}
    @Override public boolean pacing(){return controls.pacing();}
    @Override public void onWindowFocusChanged(boolean focus){
        super.onWindowFocusChanged(focus);
        if(focus)focused=true;
        else if(focused)woke=false;
        if(!focus&&controls!=null)controls.unfocused();
    }
    @Override public void onUserLeaveHint(){woke=false;super.onUserLeaveHint();}
    void retentionLost(){
        if(!finished&&!video)fail("蓝牙连接已中断，请重新投屏。");
    }
    void endProjection(){
        stop();
        if(!isFinishing())finish();
    }
    void senderLeft(){
        if(AirStandby.automatic(this)){
            if(woke&&session!=null)PadScreenAdmin.lock(this,session);
            endProjection();return;
        }
        if(finished||!video||restarting)return;
        video=false;
        if(!foreground||session==null||!controls.standby(route())){
            fail("Mac 已断开。可返回后重新连接。");return;
        }
        restarting=true;
        Log.i(TAG,"standby HID paused");
        if(automatic!=null)automatic.setVisibility(View.GONE);
        clearCode();waiting.setVisibility(View.VISIBLE);back.setVisibility(View.VISIBLE);
        licenses.setVisibility(View.GONE);
        heading.setText("等待同一台 Mac");
        help.setText("蓝牙已保留，触摸已暂停。离开此页会断开。");
        if(!controls.extended())ui.postDelayed(expiry,AirContinuity.WINDOW_MS);
        else Log.i(TAG,"extended wait selected");
        ui.postDelayed(checkWaiting,20_000L);
        session.standby(()->{
            if(finished||!foreground||!controls.waiting())return;
            restarting=false;
            ready(AirSession.NAME);
        });
    }
    @Override public void error(){fail("视频解码未能启动。请尝试较低的输出分辨率。");}
    void fail(String reason){
        if(finished)return;
        if(AirStandby.automatic(this)){
            if(foreground)Toast.makeText(this,reason,Toast.LENGTH_SHORT).show();
            endProjection();return;
        }
        stop();video=false;
        if(automatic!=null)automatic.setVisibility(View.GONE);
        waiting.setVisibility(View.VISIBLE);back.setVisibility(View.VISIBLE);
        heading.setText("接收已停止");help.setText(reason);
        Log.i(TAG,"stopped "+reason);
    }
    private void stop(){
        if(finished)return;
        finished=true;ui.removeCallbacksAndMessages(null);dim(false);clearCode();hideForget();
        if(controls!=null)controls.stop();
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        if(session!=null){session.close();session=null;}
        AirStandby.release(this);
        if(lease!=null)lease.close();
    }
    @Override public void onBackPressed(){
        if(video&&controls!=null&&controls.reveal())return;
        super.onBackPressed();
    }
    @Override public void surfaceCreated(SurfaceHolder h){begin();}
    @Override public void surfaceChanged(SurfaceHolder h,int f,int w,int b){}
    @Override public void surfaceDestroyed(SurfaceHolder h){if(!finished)fail("显示区域已关闭。");}
    @Override public void onPause(){woke=false;foreground=false;stop();super.onPause();if(!isFinishing())finish();}
    @Override public void onDestroy(){stop();super.onDestroy();}
}
