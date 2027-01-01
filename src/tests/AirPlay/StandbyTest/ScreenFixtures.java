package local.padside.touch;

class ComponentName {ComponentName(Context c,Class<?> type){}}
class DeviceAdminInfo {static final int USES_POLICY_FORCE_LOCK=3;}
class DeviceAdminReceiver {public void onDisabled(Context c,Intent i){}}
class DevicePolicyManager {
    boolean active;
    int locks;
    boolean isAdminActive(ComponentName n){return active;}
    boolean hasGrantedPolicy(ComponentName n,int p){return active&&p==DeviceAdminInfo.USES_POLICY_FORCE_LOCK;}
    void lockNow(){locks++;}
}
class Bundle {}
class WindowManager {static class LayoutParams {static int FLAG_SECURE=1;}}
class Window {void addFlags(int flags){}}
class Activity extends Context {
    Intent event;
    boolean ended,aboveLock;
    static int wakeups;
    public void onCreate(Bundle b){} public void onResume(){} public void onPause(){}
    public void onUserLeaveHint(){} public void onDestroy(){} public void onWindowFocusChanged(boolean focus){}
    Window getWindow(){return new Window();}
    Intent getIntent(){return event;}
    boolean isFinishing(){return ended;} boolean isDestroyed(){return ended;}
    void finish(){ended=true;} boolean hasWindowFocus(){return !ended;}
    void setShowWhenLocked(boolean on){aboveLock=on;}
    void setTurnScreenOn(boolean on){if(on){wakeups++;off=false;}}
    void setContentView(LinearLayout layout){}
}
class Gravity {static final int CENTER=1;}
class LinearLayout {
    static int VERTICAL=1;
    LinearLayout(Context c){}
    void setOrientation(int orient){} void setGravity(int g){}
    void setBackgroundColor(int color){} void addView(TextView t){}
}
class TextView {
    TextView(Context c){}
    void setText(String s){} void setTextColor(int c){} void setTextSize(int n){}
}
class Button extends TextView {
    Button(Context c){super(c);}
    void setFilterTouchesWhenObscured(boolean b){}
    void setOnClickListener(java.util.function.Consumer<Button> action){}
}
