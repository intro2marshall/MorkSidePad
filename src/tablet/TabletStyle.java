package local.padside.touch;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.*;

final class TabletStyle {
    static final int BG=0xff191a1f,CARD=0xff282a30,BORDER=0x16ffffff,AIR=0xff202a38,
        TEXT=0xfff6f6f8,MUTED=0xffb3b4bf,BLUE=0xff157bf1,LINK=0xff69b3ff,SUBTLE=0xff34373f,
        GOOD=0xff54ce8e,RED=0xffff8880;
    static final int FULL=-1,FIT=-2;
    static int dp(Context c,float value){return Math.round(value*c.getResources().getDisplayMetrics().density);}
    static GradientDrawable round(Context c,int fill,int stroke,int radius) {
        GradientDrawable shape=new GradientDrawable();
        shape.setCornerRadius(dp(c,radius));shape.setColor(fill);
        if(stroke!=0)shape.setStroke(Math.max(1,dp(c,1)),stroke);
        return shape;
    }
    static void clickable(View v,int fill,int stroke,int radius,View.OnClickListener listener){
        Context c=v.getContext();
        v.setSaveEnabled(false);
        v.setBackground(new RippleDrawable(ColorStateList.valueOf(0x35ffffff),
            round(c,fill,stroke,radius),round(c,Color.WHITE,0,radius)));
        v.setFilterTouchesWhenObscured(true);
        v.setOnClickListener(listener);v.setFocusable(true);
    }
    static TextView text(Context c,String value,int size,int color,boolean bold){
        TextView view=new TextView(c);
        view.setSaveEnabled(false);view.setText(value);view.setTextColor(color);view.setTextSize(size);
        view.setGravity(Gravity.CENTER_VERTICAL|Gravity.START);view.setIncludeFontPadding(false);
        if(bold)view.setTypeface(Typeface.create(Typeface.DEFAULT,650,false));
        return view;
    }
    static Button button(Context c,String label,boolean primary,View.OnClickListener listener){
        Button b=new Button(c);b.setText(label);b.setAllCaps(false);b.setTextSize(17);
        b.setTextColor(TEXT);b.setTypeface(Typeface.create(Typeface.DEFAULT,600,false));
        b.setGravity(Gravity.CENTER);b.setLetterSpacing(0);b.setIncludeFontPadding(false);
        b.setStateListAnimator(null);b.setElevation(0);
        b.setMinHeight(dp(c,48));b.setMinimumHeight(dp(c,48));
        b.setMinWidth(dp(c,80));b.setMinimumWidth(dp(c,80));
        b.setPadding(dp(c,18),dp(c,8),dp(c,18),dp(c,8));
        clickable(b,primary?BLUE:SUBTLE,primary?0:BORDER,26,listener);
        return b;
    }
    static LinearLayout line(Context c,boolean vertical){
        LinearLayout row=new LinearLayout(c);
        row.setOrientation(vertical?LinearLayout.VERTICAL:LinearLayout.HORIZONTAL);
        row.setGravity(vertical?Gravity.START:Gravity.CENTER_VERTICAL);
        row.setSaveEnabled(false);return row;
    }
    static LinearLayout.LayoutParams params(int width,int height){return new LinearLayout.LayoutParams(width,height);}
    static LinearLayout.LayoutParams grow(){return new LinearLayout.LayoutParams(0,FIT,1);}
    static void below(LinearLayout column,View child,int height,int topDp){
        LinearLayout.LayoutParams params=params(FULL,height);
        params.topMargin=dp(column.getContext(),topDp);
        column.addView(child,params);
    }
}
