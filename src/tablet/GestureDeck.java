package local.padside.touch;

import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.*;
import android.widget.*;

// Lives in the same window as the video. No floating permission, extra
// activity, persistent handle, global gesture listener or saved touch trace.
final class GestureDeck {
    private static final String[] LABEL={"","调度中心","当前 App 窗口","上一空间","下一空间","应用列表","显示桌面",
        "撤销","重做","拷贝","粘贴","上一应用","下一应用","应用切换器"};
    private static final String[] SHAPE={"","上滑","下滑","左滑","右滑","捏合","张开","捏合并停顿","轻点两次"};
    private static final int WHITE=0xfff6f8ff, GREY=0xffbdc6d5, BLUE=0xff87c2ff;
    private final DisplayActivity owner;
    private final FrameLayout root;
    private final GestureInput input;
    private final float density;
    private FrameLayout panel;
    private TextView status,detail,history,tip;
    private final Runnable hideTip=this::clearHint;
    private String last3="待检测",last4="待检测",last5="待检测";
    private boolean test,five;
    GestureDeck(DisplayActivity owner,FrameLayout root,GestureInput input){
        this.owner=owner;this.root=root;this.input=input;
        density=owner.getResources().getDisplayMetrics().density;
    }
    private int dp(int size){return Math.round(size*density);}
    boolean open(){return panel!=null;}
    boolean detecting(){return test&&open();}
    private GradientDrawable card(int color,int radius){
        GradientDrawable g=new GradientDrawable();
        g.setColor(color);g.setCornerRadius(dp(radius));return g;
    }
    private TextView label(String text,int size,int color){
        TextView v=new TextView(owner);v.setText(text);v.setTextSize(size);v.setTextColor(color);
        v.setGravity(Gravity.CENTER);v.setIncludeFontPadding(false);return v;
    }
    private Button button(String caption,boolean primary,Runnable op){
        Button v=new Button(owner);v.setAllCaps(false);v.setText(caption);v.setTextSize(16);
        v.setTextColor(WHITE);v.setPadding(dp(12),0,dp(12),0);v.setMinWidth(0);
        v.setBackground(new android.graphics.drawable.RippleDrawable(
            android.content.res.ColorStateList.valueOf(0x35ffffff),
            card(primary?0xff146ee4:0xff303745,14),null));
        v.setFilterTouchesWhenObscured(true);v.setOnClickListener(b->op.run());return v;
    }
    private LinearLayout row(LinearLayout box){
        LinearLayout l=new LinearLayout(owner);l.setOrientation(LinearLayout.HORIZONTAL);
        l.setGravity(Gravity.CENTER);box.addView(l,-1,-2);return l;
    }
    private void cell(LinearLayout row,Button btn){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(0,dp(61),1);
        p.setMargins(dp(5),dp(5),dp(5),dp(5));row.addView(btn,p);
    }
    private void line(LinearLayout box,TextView text,int margin){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);
        p.bottomMargin=dp(margin);box.addView(text,p);
    }
    void show(int actions,boolean diagnose){
        close();clearHint();test=diagnose;
        int mode=input.fiveMode();five=mode>=0;
        panel=new FrameLayout(owner);panel.setMotionEventSplittingEnabled(false);
        panel.setClickable(true);panel.setBackgroundColor(test?0xff111721:0xd9090c13);
        LinearLayout box=new LinearLayout(owner);box.setOrientation(LinearLayout.VERTICAL);
        box.setGravity(Gravity.CENTER);box.setPadding(dp(24),dp(22),dp(24),dp(20));
        TextView title=label(test?"手势检测":"平板手势",23,WHITE);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        line(box,title,14);
        if(test){
            status=label("在屏幕中央滑动或捏合",32,BLUE);
            detail=label(five?"依次试试三指、四指和五指。这里的动作不会发给 Mac。":
                "先用三指，再用四指。这里的动作不会发给 Mac。",17,GREY);
            history=label("",16,WHITE);
            line(box,status,16);line(box,detail,28);line(box,history,32);
            if(five)line(box,label("五指左滑移到平板，右滑移回 Mac，上滑切换复制和扩展。",16,GREY),22);
            last3=last4=last5="待检测";history();
            panel.setOnTouchListener((v,e)->input.touch(e,true));
        }else{
            box.setBackground(card(0xff1b202b,26));
            line(box,label("单指点按即可执行。可从「副屏控制」再次打开。",15,GREY),16);
            if(five){
                line(box,label(mode==1?"当前为复制模式。移窗前请先切回扩展。":"五指手势    ·    当前为扩展模式",15,BLUE),5);
                LinearLayout tools=row(box);
                cell(tools,button("左滑 · 全移到平板",false,()->input.shortcut(14)));
                cell(tools,button("右滑 · 全移回 Mac",false,()->input.shortcut(15)));
                cell(tools,button(mode==1?"上滑 · 切回扩展":"上滑 · 复制屏幕",false,()->input.shortcut(16)));
                tools.setPadding(0,0,0,dp(10));
            }
            int column=0;LinearLayout list=null;
            for(int action=1;action<LABEL.length;action++){
                if((actions&(1<<(action-1)))==0)continue;
                final int id=action;
                if(column++%3==0)list=row(box);
                cell(list,button(LABEL[id],false,()->input.shortcut(id)));
            }
            box.setClickable(true);
            panel.setOnClickListener(v->close());
        }
        LinearLayout bar=row(box);bar.setPadding(0,dp(15),0,0);
        cell(bar,button(test?"手势快捷操作":"检测手势",false,()->input.open(!test)));
        if(!test)cell(bar,button("回到平板",false,()->{close();owner.moveTaskToBack(true);}));
        cell(bar,button("返回副屏",true,this::close));
        int width=Math.min(Math.max(1,root.getWidth()-dp(36)),dp(test?780:five?730:610));
        FrameLayout.LayoutParams frame=new FrameLayout.LayoutParams(width,-2,Gravity.CENTER);
        if(!test){
            ScrollView scroll=new ScrollView(owner);scroll.addView(box);
            frame.setMargins(0,dp(12),0,dp(12));panel.addView(scroll,frame);
        }else panel.addView(box,frame);
        root.addView(panel,new FrameLayout.LayoutParams(-1,-1));
    }
    private void history(){history.setText("三指   "+last3+"          四指   "+last4+(five?"          五指   "+last5:""));}
    void count(int fingers){
        if(!detecting())return;
        status.setText("收到 "+fingers+" 个触点");detail.setText("请继续移动，然后松开手指");
    }
    void result(int fingers,int shape,boolean cancelled){
        if(!detecting())return;
        String what=cancelled?"中断":shape>0?SHAPE[shape]:"未识别";
        status.setText(fingers+" 指 · "+what);
        detail.setText(cancelled?"系统中断或触点不完整。可用下方快捷操作。":
            fingers==5&&five?(shape==0?"五指只识别左滑、右滑和上滑。":
                (shape==TabletStroke.LEFT?"全部窗口移到平板":shape==TabletStroke.RIGHT?"全部窗口移回 Mac":"切换复制和扩展")+"，未发送到 Mac。"):
            shape>0?"手势已完整送达 MorkSidePad，未发送到 Mac":"请让三指或四指一起落下，再向同一方向移动或捏合");
        if(fingers==3)last3=what;
        if(fingers==4)last4=what;
        if(fingers==5&&five)last5=what;
        history();
    }
    void close(){
        if(panel!=null){input.abort();root.removeView(panel);panel=null;}
        status=detail=history=null;last3=last4=last5="待检测";test=five=false;
    }
    void fiveResult(int result,int action,int mode){
        switch(result){
            case 1:
                hint(action==14?"窗口已移到平板":action==15?"窗口已移回 Mac":
                    mode==1?"已切换到复制模式":"已切换到扩展模式");break;
            case 2:hint("这块屏幕上没有可移动的窗口");break;
            case 3:hint("操作失败，请检查 Mac 上的显示设置");break;
            case 4:hint("当前为复制模式，请先五指上滑切回扩展");break;
            case 5:hint("请在 Mac 的「隐私与安全性 → 辅助功能」中允许 MorkSidePad");break;
            case 6:hint("上一项操作尚未完成，请稍后再试");break;
            case 7:hint("当前设备或显示方式不支持此操作");break;
            case 8:hint("部分窗口受系统或应用限制，无法移动");break;
        }
    }
    void hint(String message){
        if(open()||!owner.foreground||!owner.hasWindowFocus())return;
        clearHint();tip=label(message,15,WHITE);tip.setPadding(dp(19),dp(11),dp(19),dp(11));
        tip.setBackground(card(0xee171b23,22));
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL);
        p.bottomMargin=dp(52);root.addView(tip,p);
        owner.ui.postDelayed(hideTip,2150);
    }
    void clearHint(){
        owner.ui.removeCallbacks(hideTip);
        if(tip!=null){root.removeView(tip);tip=null;}
    }
}
