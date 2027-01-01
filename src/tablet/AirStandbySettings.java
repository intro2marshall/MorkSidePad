package local.padside.touch;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.NotificationManager;
import android.app.admin.DevicePolicyManager;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayList;

public final class AirStandbySettings extends Activity {
    private static final int PERMISSIONS=71,ADMIN=72;
    private static final int BLUE=TabletStyle.LINK, BODY=0xffd1d2d9, MUTED=TabletStyle.MUTED;
    private LinearLayout column;
    private TextView state,notice,fullScreen;
    private Button toggle,appSettings,overlay,screenOff,lock,removeAdmin;
    private boolean requesting,resumed,pendingEnable,tried,addingAdmin;
    private String problem="";

    private int dp(int size){return Math.round(size*getResources().getDisplayMetrics().density);}
    private void add(View view,int width,int margin){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(width,-2);
        p.topMargin=dp(margin);
        column.addView(view,p);
    }
    private TextView text(String value,int size,int color,int margin,boolean heading){
        TextView t=new TextView(this);
        t.setText(value);t.setTextSize(size);t.setTextColor(color);
        t.setLineSpacing(dp(3),1.08f);
        if(heading){
            t.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
            t.setAccessibilityHeading(true);
        }
        add(t,-1,margin);
        return t;
    }
    private Button action(String label,int margin){
        Button b=new Button(this);
        b.setText(label);b.setAllCaps(false);b.setTextSize(15);b.setMinHeight(dp(48));
        b.setGravity(Gravity.CENTER);b.setPadding(dp(20),dp(10),dp(20),dp(10));
        b.setFilterTouchesWhenObscured(true);b.setSaveEnabled(false);
        style(b,false);add(b,-2,margin);
        return b;
    }
    private void style(Button b,boolean primary){
        GradientDrawable bg=new GradientDrawable();
        bg.setCornerRadius(dp(24));bg.setColor(primary?TabletStyle.BLUE:TabletStyle.SUBTLE);
        b.setTextColor(TabletStyle.TEXT);
        b.setBackground(new RippleDrawable(ColorStateList.valueOf(0x35ffffff),bg,null));
    }
    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);
        setTitle("AirPlay 后台接收");
        if(Build.VERSION.SDK_INT<35)getWindow().setDecorFitsSystemWindows(false);
        ScrollView scroll=new ScrollView(this);
        scroll.setBackgroundColor(TabletStyle.BG);
        scroll.setOnApplyWindowInsetsListener((v,insets)->{
            Insets bars=insets.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout());
            v.setPadding(bars.left,bars.top,bars.right,bars.bottom);
            return insets;
        });
        column=new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        column.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->{
            int side=Math.max(dp(22),(r-l-dp(760))/2);
            if(v.getPaddingLeft()!=side)v.setPadding(side,dp(24),side,dp(32));
        });
        scroll.addView(column,new ScrollView.LayoutParams(-1,-2));
        action("返回 MorkSidePad",0).setOnClickListener(v->finish());
        text("AirPlay 后台接收",28,Color.WHITE,20,true);
        state=text("",16,BLUE,6,false);
        state.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        text("首次请在首页点「接收 AirPlay」完成配对。已记住的 AirPlay 设备都可投屏，只有通过无线和蓝牙核验后才会自动开启触控。请和 Mac 连接同一 Wi-Fi。",16,BODY,12,false);
        text("开启需要附近设备和通知权限。后台会保留一条通知，重启后尝试恢复，待机会多耗一些电。",14,MUTED,8,false);
        toggle=action("开启后台接收",16);
        toggle.setOnClickListener(v->change());
        notice=text("",15,0xffffcd91,12,false);
        notice.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        appSettings=action("前往应用设置",10);
        appSettings.setOnClickListener(v->settings(Settings.ACTION_APPLICATION_DETAILS_SETTINGS));
        View line=new View(this);line.setBackgroundColor(TabletStyle.SUBTLE);line.setMinimumHeight(dp(1));
        add(line,-1,24);
        text("自动全屏",20,Color.WHITE,20,true);
        fullScreen=text("",15,BODY,8,false);
        text("允许「显示在其他应用上层」后，已配对的 Mac 投屏时，MorkSidePad 可自动打开 AirPlay 接收页。若解锁后进入桌面，MorkSidePad 也会在验证原 Mac 后尝试回到无线副屏。不会显示浮窗。",14,MUTED,8,false);
        text("无线副屏无需开启「AirPlay 后台接收」。允许附近设备、通知和自动全屏后，副屏连接期间和锁屏等待恢复时会保留一条通知，可在通知中取消。",14,MUTED,8,false);
        overlay=action("",12);
        overlay.setOnClickListener(v->settings(Settings.ACTION_MANAGE_OVERLAY_PERMISSION));
        text("熄屏待机",20,Color.WHITE,24,true);
        text("开启后，熄屏时仍等待投屏，会增加耗电。已记住的 Mac 开始投屏时，MorkSidePad 会尝试点亮平板。设置了锁屏密码时，请先解锁，画面和触控会在解锁后接续。若系统拦截，请解锁后点通知。",15,BODY,8,false);
        screenOff=action("",12);
        screenOff.setOnClickListener(v->{
            AirStandby.dark(this,!AirStandby.dark(this));render();
        });
        text("断开投屏后锁屏",20,Color.WHITE,24,true);
        text("默认按系统超时熄屏。仅当 MorkSidePad 唤亮了平板且投屏仍在前台，断开时才尝试立即锁屏。Mac 突然掉线也可能触发。再次解锁可能需要输入密码。",15,BODY,8,false);
        text("此功能需要设备管理权限，只申请锁屏。关闭功能后仍可单独停用这项权限。",14,MUTED,8,false);
        lock=action("",12);lock.setOnClickListener(v->toggleLock());
        removeAdmin=action("停用设备管理权限",10);
        removeAdmin.setOnClickListener(v->removePolicy());
        if("Xiaomi".equalsIgnoreCase(Build.MANUFACTURER))
            text("若系统仍拦截接收，请检查 MorkSidePad 的「后台弹出界面」「后台自启动」和电量限制。",14,MUTED,20,false);
        setContentView(scroll);
    }
    private boolean granted(String permission){
        return checkSelfPermission(permission)==PackageManager.PERMISSION_GRANTED;
    }
    private boolean bluetooth(){return granted(Manifest.permission.BLUETOOTH_CONNECT);}
    private boolean notifications(){
        if(Build.VERSION.SDK_INT>=33&&!granted(Manifest.permission.POST_NOTIFICATIONS))return false;
        NotificationManager manager=getSystemService(NotificationManager.class);
        return manager!=null&&manager.areNotificationsEnabled();
    }
    private void render(){
        boolean on=AirStandby.enabled(this);
        state.setText(on?"已开启 · 可在 Mac 的「屏幕镜像」中选择平板":"已关闭 · 仍可在首页手动选择「接收 AirPlay」");
        toggle.setText(on?"关闭后台接收":"开启后台接收");
        toggle.setEnabled(!requesting&&!pendingEnable);style(toggle,!on);
        boolean bt=bluetooth(),notify=notifications();
        boolean allowed=Settings.canDrawOverlays(this);
        boolean needsHelp=(on||tried)&&(!bt||!notify);
        boolean wirelessHelp=allowed && (!bt || !notify);
        String message=problem;
        if(needsHelp&&!requesting&&message.isEmpty()){
            String missing=!bt&&!notify?"附近设备和通知":!bt?"附近设备":"通知";
            message="请在应用设置里允许"+missing+"权限。"+(on?"":"返回后再点「开启后台接收」。");
        }
        if(wirelessHelp&&!needsHelp&&!requesting&&message.isEmpty())
            message="如需在无线副屏锁屏期间保留恢复通知，请在应用设置中允许附近设备和通知。";
        notice.setText(message);
        notice.setVisibility(message.isEmpty()?View.GONE:View.VISIBLE);
        appSettings.setVisibility((needsHelp||wirelessHelp)&&!requesting?View.VISIBLE:View.GONE);
        fullScreen.setText(allowed?"已允许自动全屏。":
            "尚未允许自动全屏。AirPlay 后台接收无法自动亮屏，请解锁后点通知接收。");
        overlay.setText(allowed?"管理自动全屏权限":"前往系统设置开启自动全屏");
        boolean dark=on&&AirStandby.dark(this),sleep=PadScreenAdmin.enabled(this);
        screenOff.setEnabled(on);screenOff.setAlpha(on?1f:.45f);
        screenOff.setText(!on?"请先开启后台接收":dark?"关闭熄屏待机":"开启熄屏待机");
        lock.setEnabled(dark&&!addingAdmin);lock.setAlpha(dark?1f:.45f);
        lock.setText(!dark?"请先开启熄屏待机":sleep?"关闭断开后锁屏":"开启断开后锁屏");
        removeAdmin.setVisibility(PadScreenAdmin.active(this)?View.VISIBLE:View.GONE);
    }
    private void toggleLock(){
        if(!resumed||addingAdmin||!AirStandby.dark(this))return;
        if(PadScreenAdmin.enabled(this)){PadScreenAdmin.set(this,false);render();return;}
        new AlertDialog.Builder(this).setTitle("允许投屏结束后锁屏？")
            .setMessage("任何已记住的 AirPlay 设备都能请求投屏。若本次由 MorkSidePad 唤亮平板，投屏设备断开或掉线时，平板可能立即锁屏。下次解锁可能需要密码。你可以随时在这里关闭并停用权限。")
            .setNegativeButton("取消",null).setPositiveButton("继续",(dialog,which)->{
                if(!resumed||!AirStandby.dark(this))return;
                if(PadScreenAdmin.active(this)){PadScreenAdmin.set(this,true);render();return;}
                Intent ask=new Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
                    .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN,PadScreenAdmin.component(this))
                    .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION,"仅用于 MorkSidePad 唤亮平板后，结束投屏时锁屏。");
                addingAdmin=true;
                try{startActivityForResult(ask,ADMIN);}
                catch(RuntimeException unavailable){addingAdmin=false;problem="系统不支持设备管理授权，将按系统超时熄屏。";render();}
            }).show();
    }
    private void removePolicy(){
        new AlertDialog.Builder(this).setTitle("停用 MorkSidePad 的设备管理权限？")
            .setMessage("断开投屏后将按系统超时熄屏。")
            .setNegativeButton("取消",null).setPositiveButton("停用",(dialog,which)->{
                PadScreenAdmin.set(this,false);
                try{getSystemService(DevicePolicyManager.class).removeActiveAdmin(PadScreenAdmin.component(this));}
                catch(RuntimeException unavailable){problem="请在系统设置的「设备管理应用」中停用 MorkSidePad。";}
                render();
                removeAdmin.postDelayed(()->{if(resumed&&!isFinishing())render();},800);
            }).show();
    }
    @Override protected void onActivityResult(int request,int result,Intent data){
        super.onActivityResult(request,result,data);
        if(request==ADMIN&&addingAdmin){
            addingAdmin=false;
            PadScreenAdmin.set(this,result==RESULT_OK);
            render();
        }
    }
    private void settings(String action){
        try{
            startActivity(new Intent(action,Uri.fromParts("package",getPackageName(),null)));
        }catch(RuntimeException unavailable){
            problem="未能打开系统设置，请在「设置 → 应用管理 → MorkSidePad」中查看权限。";
            render();
        }
    }
    private void change(){
        if(!resumed||requesting||pendingEnable)return;
        problem="";tried=false;
        if(AirStandby.enabled(this)){
            AirStandby.disable(this);
        }else if(!AirStandby.remembers(this)){
            problem="请先返回首页，点「接收 AirPlay」，用这台 Mac 完成一次投屏配对。";
        }else if(AirPairProvider.current(this)==null){
            problem="请先断开正在使用的副屏。若尚未配对，请返回设备首页点「添加电脑」。";
        }else{
            tried=true;
            ArrayList<String> missing=new ArrayList<>();
            if(!bluetooth())missing.add(Manifest.permission.BLUETOOTH_CONNECT);
            if(Build.VERSION.SDK_INT>=33&&!granted(Manifest.permission.POST_NOTIFICATIONS))
                missing.add(Manifest.permission.POST_NOTIFICATIONS);
            if(missing.isEmpty()){
                pendingEnable=true;
                complete();
            }else{
                requesting=true;
                try{requestPermissions(missing.toArray(new String[0]),PERMISSIONS);}
                catch(RuntimeException unavailable){requesting=false;}
            }
        }
        render();
    }
    // Permission results can arrive before onResume. Only the in-flight
    // button action may start the service, and only while this page is live.
    private void complete(){
        if(!pendingEnable||!resumed||isFinishing()||isDestroyed())return;
        pendingEnable=false;
        if(!bluetooth()||!notifications()||AirStandby.enabled(this))return;
        if(!AirStandby.enable(this))problem="后台接收未能启动。请检查 Wi-Fi 和配对状态，稍后再试。";
    }
    @Override public void onRequestPermissionsResult(int request,String[] permissions,int[] results){
        super.onRequestPermissionsResult(request,permissions,results);
        if(request!=PERMISSIONS||!requesting)return;
        requesting=false;
        pendingEnable=results.length>0&&results.length==permissions.length;
        for(int result:results)if(result!=PackageManager.PERMISSION_GRANTED)pendingEnable=false;
        complete();render();
    }
    @Override public void onResume(){
        super.onResume();resumed=true;
        AirStandby.resumeEnabled(this);
        complete();render();
    }
    @Override public void onPause(){resumed=false;super.onPause();}
}
