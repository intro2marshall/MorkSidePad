package local.padside.touch;

import android.graphics.Typeface;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** In-activity sheet, so losing focus to a different app always aborts pairing. */
final class LanPairPrompt {
    private static final int FULL=ViewGroup.LayoutParams.MATCH_PARENT, FIT=ViewGroup.LayoutParams.WRAP_CONTENT;
    private final DisplayActivity activity;
    private final FrameLayout shade;
    private final TextView title, detail, code;
    private final Button confirm;
    private boolean protectedHere;
    private final Runnable cancel;

    LanPairPrompt(DisplayActivity activity,Runnable cancel){
        this.activity=activity;
        this.cancel=cancel;
        shade=new FrameLayout(activity);
        shade.setBackgroundColor(0x99000000);
        shade.setClickable(true);
        shade.setFocusableInTouchMode(true);
        shade.setPadding(dp(18),dp(22),dp(18),dp(22));
        ScrollView container=new ScrollView(activity);
        container.setBackground(TabletStyle.round(activity,TabletStyle.CARD,TabletStyle.BORDER,24));
        container.setElevation(dp(10));
        container.setClipToOutline(true);
        int contentWidth=activity.getWindow().getDecorView().getWidth();
        if(contentWidth==0)contentWidth=activity.getResources().getDisplayMetrics().widthPixels;
        int width=Math.min(dp(500),Math.max(1,contentWidth-dp(36)));
        shade.addView(container,new FrameLayout.LayoutParams(width,FIT,Gravity.CENTER));
        LinearLayout panel=new LinearLayout(activity);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setPadding(dp(24),dp(26),dp(24),dp(22));
        container.addView(panel,new ScrollView.LayoutParams(FULL,FIT));
        title=text(22,true);title.setAccessibilityHeading(true);
        detail=text(15,false);detail.setLineSpacing(dp(3),1);
        detail.setTextColor(TabletStyle.MUTED);
        code=text(23,true);
        code.setTypeface(Typeface.MONOSPACE,Typeface.BOLD);
        code.setBackground(TabletStyle.round(activity,TabletStyle.AIR,TabletStyle.BORDER,12));
        code.setTextColor(TabletStyle.LINK);
        code.setPadding(dp(10),dp(15),dp(10),dp(15));
        code.setSingleLine();
        code.setAutoSizeTextTypeUniformWithConfiguration(10,24,1,TypedValue.COMPLEX_UNIT_SP);
        panel.addView(title,params(0));
        panel.addView(detail,params(12));
        panel.addView(code,params(19));
        confirm=TabletStyle.button(activity,"",true,null);
        panel.addView(confirm,params(22));
        Button cancelButton=TabletStyle.button(activity,"取消",false,v->this.cancel.run());
        panel.addView(cancelButton,params(9));
        activity.addContentView(shade,new ViewGroup.LayoutParams(FULL,FULL));
        shade.requestFocus();
    }
    private LinearLayout.LayoutParams params(int margin){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(FULL,FIT);
        p.topMargin=dp(margin);
        return p;
    }
    private int dp(int value){return TabletStyle.dp(activity,value);}
    private TextView text(int size,boolean bold){
        TextView t=TabletStyle.text(activity,"",size,TabletStyle.TEXT,bold);
        t.setGravity(Gravity.CENTER);
        t.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        return t;
    }
    void discover(String service,String address){
        int secure=WindowManager.LayoutParams.FLAG_SECURE;
        if((activity.getWindow().getAttributes().flags & secure)==0){
            activity.getWindow().addFlags(secure);
            protectedHere=true;
        }
        title.setText("MorkSidePad · "+service.substring("morkpair-".length()));
        detail.setText("在 Mac 的 MorkSidePad 中打开「连接」，选择无线配对，再选择上方的设备。若未发现，请手动输入下方地址。\n本次邀请 2 分钟内有效。");
        code.setText(address);
        confirm.setVisibility(View.GONE);
    }
    void compare(String id,String value,Runnable accept){
        title.setText("与 Mac · "+id.substring(0,6)+" 配对");
        detail.setText("请核对两台设备上的四组字符。全部一致时，在两边分别确认。");
        code.setText(value);
        enable("一致，确认配对",accept);
    }
    void switchUSB(String id,Runnable accept){
        title.setText("切换无线连接到这台 Mac？");
        detail.setText("这台电脑已通过 USB 连接。确认后，平板仅接受下方电脑的无线连接，其他配对仍会保留。");
        code.setText("Mac · "+id.substring(0,6));
        enable("切换并继续",accept);
    }
    private void enable(String title,Runnable accept){
        confirm.setText(title);
        confirm.setVisibility(View.VISIBLE);
        confirm.setOnClickListener(v->{
            if(!activity.hasWindowFocus() || !activity.foreground || !activity.screenUnlocked()){
                cancel.run();return;
            }
            confirm.setEnabled(false);confirm.setAlpha(0.65f);confirm.setText("等待 Mac 确认…");
            accept.run();
        });
        shade.announceForAccessibility(this.title.getText());
    }
    void dismiss(){
        code.setText("");
        if(shade.getParent() instanceof ViewGroup)((ViewGroup)shade.getParent()).removeView(shade);
        if(protectedHere){
            activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
            protectedHere=false;
        }
    }
}
