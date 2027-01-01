package local.padside.touch;

import android.app.Activity;
import android.app.KeyguardManager;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.view.Gravity;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

// Only this prompt is visible while locked. It never owns a Surface, a
// sender name, a PIN, a frame, or an input connection.
public final class AirWakeActivity extends Activity {
    private final Handler main=new Handler(Looper.getMainLooper());
    private boolean resumed,asking,attempted,forwarded;
    private KeyguardManager guard;
    @Override public void onCreate(Bundle saved){
        super.onCreate(saved);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        guard=getSystemService(KeyguardManager.class);
        PowerManager power=getSystemService(PowerManager.class);
        if(guard==null||power==null||!AirStandby.register(this)){finish();return;}
        setShowWhenLocked(true);
        if(!power.isInteractive()){
            AirStandby.turningOn(this);
            setTurnScreenOn(true);
        }
        LinearLayout layout=new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);layout.setGravity(Gravity.CENTER);
        layout.setBackgroundColor(0xff0c1520);
        TextView title=new TextView(this);
        title.setText("MorkSidePad · 已收到 AirPlay 投屏");title.setTextSize(22);
        title.setTextColor(0xffc1d0e2);layout.addView(title);
        Button button=new Button(this);
        button.setText("解锁后接收");button.setFilterTouchesWhenObscured(true);
        button.setOnClickListener(v->requestUnlock());layout.addView(button);
        Button cancel=new Button(this);
        cancel.setText("暂不接收");cancel.setOnClickListener(v->finish());layout.addView(cancel);
        setContentView(layout);
        main.postDelayed(this::finish,AirInvite.WINDOW);
    }
    @Override public void onResume(){
        super.onResume();resumed=true;
        main.post(this::checkUnlock);
    }
    @Override public void onWindowFocusChanged(boolean focused){
        super.onWindowFocusChanged(focused);
        if(focused)checkUnlock();
    }
    void checkUnlock(){
        if(!resumed||isFinishing()||isDestroyed()||forwarded||!hasWindowFocus())return;
        if(!AirStandby.unlocked(this)){
            if(!attempted&&!guard.isDeviceSecure()&&guard.isKeyguardLocked())requestUnlock();
            return;
        }
        Intent next=AirStandby.afterUnlock(this);
        forwarded=true;
        setShowWhenLocked(false);
        if(next!=null)try{startActivity(next);}catch(RuntimeException blocked){/* Offer remains in the notification. */}
        finish();
    }
    private void requestUnlock(){
        if(asking||!resumed||isFinishing())return;
        if(AirStandby.unlocked(this)){checkUnlock();return;}
        attempted=asking=true;
        try{
            guard.requestDismissKeyguard(this,new KeyguardManager.KeyguardDismissCallback(){
                @Override public void onDismissSucceeded(){asking=false;main.post(AirWakeActivity.this::checkUnlock);}
                @Override public void onDismissCancelled(){asking=false;}
                @Override public void onDismissError(){asking=false;}
            });
        }catch(RuntimeException unavailable){asking=false;}
    }
    @Override public void onUserLeaveHint(){super.onUserLeaveHint();if(!asking)finish();}
    @Override public void onPause(){resumed=false;super.onPause();}
    @Override public void onDestroy(){
        main.removeCallbacksAndMessages(null);AirStandby.dismissed(this);super.onDestroy();
    }
}
