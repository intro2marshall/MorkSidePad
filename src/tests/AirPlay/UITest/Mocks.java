package local.padside.touch;
import java.util.*;
import java.security.*;
import java.nio.charset.StandardCharsets;
class SystemClock {static long now=1; static long elapsedRealtime(){return now;} static long uptimeMillis(){return now;}}
class Handler {
    static class Task {
        final Runnable action;
        final long due;
        Task(Runnable action,long due){this.action=action;this.due=due;}
    }
    static List<Task> queue=new ArrayList<>();
    Handler(Looper l){}
    void removeCallbacks(Runnable r){queue.removeIf(t->t.action==r);}
    void postDelayed(Runnable r,long delay){queue.add(new Task(r,SystemClock.now+delay));}
    void removeCallbacksAndMessages(Object v){queue.clear();}
    // Process all scheduled callbacks chronologically, including retries
    // posted by callbacks that fire during the requested interval.
    static void step(long millis){
        long end=SystemClock.now+millis;
        for(int i=0;i<10000;i++){
            Task next=null;
            for(Task t:queue)if(t.due<=end&&(next==null||t.due<next.due))next=t;
            if(next==null){SystemClock.now=end;return;}
            SystemClock.now=next.due;queue.remove(next);next.action.run();
        }
        throw new AssertionError("Unbounded timer loop");
    }
}
class Looper {static Looper getMainLooper(){return null;}}
class Manifest {static class permission {static String BLUETOOTH_CONNECT="bluetooth_connect";}}
class PackageManager {static int PERMISSION_GRANTED=0;}
class Log {static void i(String tag,String msg){}}
class Color {static int WHITE=-1;}
class GradientDrawable {void setColor(int c){}}
class Gravity {static int CENTER=1,TOP=2,CENTER_HORIZONTAL=4;}
class View {
    static int VISIBLE=1,GONE=0;
    int visibility=VISIBLE;
    float alpha=1;
    interface Click {void click(View v);}
    interface Touch {boolean touch(View v,MotionEvent e);}
    Click onClick;
    Touch onTouch;
    void setVisibility(int v){visibility=v;}
    void setFilterTouchesWhenObscured(boolean flag){}
    void setOnClickListener(Click c){onClick=c;}
    void click(){if(visibility!=VISIBLE)throw new AssertionError("hidden click");onClick.click(this);}
    void setOnTouchListener(Touch t){onTouch=t;}
    boolean press(){return onTouch.touch(this,new MotionEvent());}
    void setAlpha(float f){alpha=f;}
    Object getBackground(){return new GradientDrawable();}
}
class MotionEvent {static int ACTION_UP=1;int getActionMasked(){return ACTION_UP;}}
class TextView extends View {
    String text="";
    TextView(AirActivity app){}
    void setTextColor(int color){}
    void setText(String s){text=s;}
    void setTextSize(int s){}
    void setGravity(int g){}
    void setPadding(int a,int b,int c,int d){}
    void setBackgroundColor(int c){}
}
class Button extends TextView {Button(AirActivity app){super(app);}void setAllCaps(boolean b){}}
class CheckBox extends Button {static CheckBox last;CheckBox(AirActivity app){super(app);last=this;} boolean value;void setChecked(boolean b){value=b;}boolean isChecked(){return value;}}
class FrameLayout extends View {
    TextView caption;
    static class LayoutParams {int topMargin; LayoutParams(int a,int b,int c){}}
    void addView(TextView v,LayoutParams p){caption=v;}
}
class LinearLayout extends View {static final int VERTICAL=1;LinearLayout(AirActivity page){}void setOrientation(int i){}void addView(View v){}}
class Display {
    static class Mode {int getPhysicalWidth(){return 2304;}int getPhysicalHeight(){return 1440;}float getRefreshRate(){return 144; }int getModeId(){return 1;}}
    float getRefreshRate(){return 144;}
    Mode getMode(){return new Mode();}
    Mode[] getSupportedModes(){return new Mode[]{getMode()};}
}
class Surface {static int FRAME_RATE_COMPATIBILITY_DEFAULT=0,CHANGE_FRAME_RATE_ALWAYS=0;void setFrameRate(float a,int b,int c){}}
class SurfaceView extends View {
    Display getDisplay(){return new Display();}
    SurfaceView getHolder(){return this;}
    Surface getSurface(){return new Surface();}
}
class WindowManager {
    static class LayoutParams {static int FLAG_SECURE=1; float preferredRefreshRate;int preferredDisplayModeId;}
    LayoutParams getAttributes(){return new LayoutParams();}
    void setAttributes(LayoutParams layout){}
    void addFlags(int flags){}
}
class WifiManager {
    static int WIFI_MODE_FULL_LOW_LATENCY=0;
    static class WifiLock {void setReferenceCounted(boolean b){}void acquire(){}boolean isHeld(){return true;}void release(){}}
    WifiLock createWifiLock(int f,String s){return new WifiLock();}
}
class AlertDialog {
    interface Listener {void call(AlertDialog d);}
    interface Click {void click(AlertDialog d,int which);}
    static int shown;
    static Builder last;
    static class Builder {
        String[] items;Click choice,positive,negative;
        Builder(AirActivity app){last=this;}
        Builder setTitle(String s){return this;}
        Builder setMessage(String s){return this;}
        Builder setItems(String[] ss,Click c){items=ss;choice=c;return this;}
        Builder setView(View v){return this;}
        Builder setPositiveButton(String s,Click c){positive=c;return this;}
        Builder setNegativeButton(String s,Click c){negative=c;return this;}
        Builder setNeutralButton(String s,Click c){return this;}
        Builder setOnCancelListener(Listener l){return this;}
        AlertDialog create(){return new AlertDialog();}
    }
    Listener dismiss;
    void setOnDismissListener(Listener l){dismiss=l;}
    void dismiss(){dismiss.call(this);}
    void show(){shown++;}
    WindowManager getWindow(){return new WindowManager();}
}
class BluetoothClass {
    static class Device {static class Major {static int COMPUTER=1,UNCATEGORIZED=2;}}
    int getMajorDeviceClass(){return Device.Major.COMPUTER;}
}
class BluetoothDevice {
    static final int DEVICE_TYPE_LE=2,BOND_BONDED=12;
    boolean bonded=true;
    int type=1;
    String mac;
    BluetoothDevice(String s){mac=s;}
    int getBondState(){return bonded?BOND_BONDED:0;}
    BluetoothClass getBluetoothClass(){return new BluetoothClass();}
    int getType(){return type;}
    String getName(){return "Test Mac";}
    String getAddress(){return mac;}
}
class BluetoothAdapter {
    boolean enabled=true;Set<BluetoothDevice> devices=new LinkedHashSet<>();
    boolean isEnabled(){return enabled;}
    Set<BluetoothDevice> getBondedDevices(){return devices;}
}
class BluetoothManager {BluetoothAdapter adapter=new BluetoothAdapter();BluetoothAdapter getAdapter(){return adapter;}}
class AirActivity {
    BluetoothManager bt=new BluetoothManager();
    AirContinuity.Route route;
    boolean focus=true,video=true,automatic=true,finishing;
    boolean autoPage,checking;
    boolean checkingRoute(){return checking;}
    boolean fromStandby(){return autoPage;}
    boolean automaticTouch(){return automatic;}
    int permission=0;
    AirActivity getResources(){return this;}
    AirActivity getApplicationContext(){return this;}
    AirActivity getDisplayMetrics(){return this;}
    int density=1;
    <T> T getSystemService(Class<T> c){return c==BluetoothManager.class?c.cast(bt):null;}
    WindowManager getWindow(){return new WindowManager();}
    boolean isFinishing(){return finishing;}
    boolean hasWindowFocus(){return focus;}
    int checkSelfPermission(String key){return permission;}
    AirContinuity.Route route(){return route;}
    boolean videoActive(){return video;}
    void retentionLost(){}
    void finish(){finishing=true;}
}
class AirTouchLink {
    interface Events {void armed(byte[] host);void linked();void failed(String reason);}
    static AirTouchLink last;
    static int starts;
    final AirContinuity.Route route;
    Events e;
    boolean closed,started;
    AirTouchLink(AirActivity p,AirContinuity.Route r,Events e){last=this;this.e=e;route=r;}
    void start(){started=true;starts++;}
    void close(){closed=true;}
}
class AirHid {
    static AirHid last;
    BluetoothDevice peer;
    boolean started,active,closed;
    int touches;
    AirHid(AirActivity page,BluetoothAdapter adapter,BluetoothDevice peer){this.peer=peer;last=this;}
    boolean activated(){return active;}
    boolean continuous(){return active&&!closed&&peer.bonded;}
    void cancel(){}
    void start(){started=true;}
    void close(){active=false;closed=true;}
    void enable(){if(!closed&&peer.bonded)active=true;}
    boolean touch(View v,MotionEvent e){if(!active||closed)throw new AssertionError("bad input");touches++;return true;}
}
