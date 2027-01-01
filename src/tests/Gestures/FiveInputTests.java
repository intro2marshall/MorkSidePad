package local.padside.touch;

import java.nio.ByteBuffer;
import java.util.ArrayList;

// JVM doubles for the Android window, touch samples and transport only.
// The script compiles the real gesture handler, recognizer and contact encoder.
class FrameLayout {
    int getWidth(){return 2880;}
    int getHeight(){return 1800;}
}
class InputDevice {static final int SOURCE_TOUCHSCREEN=1,SOURCE_MOUSE=2;}
class MotionEvent {
    static final int ACTION_DOWN=0,ACTION_UP=1,ACTION_MOVE=2,ACTION_CANCEL=3,ACTION_POINTER_DOWN=5,ACTION_POINTER_UP=6;
    static final int FLAG_CANCELED=1,FLAG_WINDOW_IS_OBSCURED=2,FLAG_WINDOW_IS_PARTIALLY_OBSCURED=4,TOOL_TYPE_FINGER=1;
    static final int[] IDS={0,2,5,13,31,22};
    final int kind,n,t,dx,dy;
    int flags,tool=TOOL_TYPE_FINGER,source=InputDevice.SOURCE_TOUCHSCREEN;
    boolean replaced;
    MotionEvent(int kind,int n,int t,int dx,int dy){this.kind=kind;this.n=n;this.t=t;this.dx=dx;this.dy=dy;}
    int getActionMasked(){return kind;}
    int getActionIndex(){return n-1;}
    int getPointerCount(){return n;}
    int getFlags(){return flags;}
    int getToolType(int i){return tool;}
    int getPointerId(int i){return replaced&&i==0?12:IDS[i];}
    boolean isFromSource(int kind){return source==kind;}
    long getEventTime(){return t;}
    float getX(int i){return 970+185*i+dx;}
    float getY(int i){return 950-(i%3)*90+dy;}
}
class NativeTouch {
    boolean gestureReady(){return true;}
    void releaseForGesture(){}
}
class GestureDeck {
    boolean visible,test;
    int lastShape,lastItem,lastResult;
    GestureDeck(DisplayActivity owner,FrameLayout content,GestureInput input){}
    boolean open(){return visible;}
    boolean detecting(){return visible&&test;}
    void show(int mask,boolean diagnose){visible=true;test=diagnose;}
    void close(){visible=false;}
    void count(int n){}
    void result(int n,int shape,boolean cancelled){lastShape=shape;}
    void hint(String text){}
    void fiveResult(int result,int item,int mode){lastItem=item;lastResult=result;}
    void clearHint(){}
}
class DisplayActivity extends ContactEncoder {
    int sequence=1;
    boolean wireless=true,showing=true,foreground=true,rendered=true,focus=true,full=true;
    NativeTouch trial;
    FrameLayout canvas=new FrameLayout();
    ArrayList<byte[]> sent=new ArrayList<>();
    boolean isWireless(){return wireless;}
    boolean wirelessRendered(int epoch){return wireless&&foreground&&showing&&rendered&&epoch==sequence;}
    boolean usbRendered(){return !wireless&&rendered;}
    boolean hasWindowFocus(){return focus;}
    boolean canAdjustGestures(){return full;}
    void hideEditor(){}
    void cancel(){}
    void sendGesture(int epoch,byte[] packet){
        if(epoch!=sequence)throw new AssertionError("wrong epoch");
        sent.add(packet);
    }
}
public class FiveInputTests {
    static int checks;
    final DisplayActivity page=new DisplayActivity();
    final GestureInput input=new GestureInput(page,page.canvas);
    static void check(boolean ok){if(!ok)throw new AssertionError("check "+(++checks));checks++;}
    void master(int mask){input.notice(page.sequence,mask,0,0);}
    void cap(){input.fiveNotice(page.sequence,1,0,0,0);}
    FiveInputTests(){master(8191);}
    void sample(int action,int n,int t,int dx,int dy){
        boolean test=input.deck.detecting();
        boolean used=input.touch(new MotionEvent(action,n,t,dx,dy),test);
        if(test||n>=3)check(used);
    }
    void down(int n){
        sample(0,1,10,0,0);
        for(int i=2;i<=n;i++)sample(5,i,10*i,0,0);
    }
    void lift(int n,int dx,int dy){
        sample(2,n,170,dx,dy);
        for(int i=n;i>=2;i--)sample(6,i,200+10*(n-i),dx,dy);
        sample(1,1,280,dx,dy);
    }
    void swipe(int n,int dx,int dy){down(n);lift(n,dx,dy);}
    void silent(){check(page.sent.isEmpty());}
    void packet(int action,int command,int fingers){
        check(page.sent.size()==1);
        ByteBuffer b=ByteBuffer.wrap(page.sent.remove(0));
        check(b.remaining()==12&&b.get()==3&&b.getInt()==7);
        check(b.get()==action&&b.get()==command&&b.get()==fingers);
        if(action==10)check((b.getShort()&65535)==32768&&(b.getShort()&65535)==32768);
    }
    void shortcuts(){
        for(int id=14;id<=16;id++){
            check(input.open(false));input.shortcut(id);packet(10,id,1);
        }
    }
    public static void main(String[] args){
        FiveInputTests f=new FiveInputTests();
        f.swipe(5,-350,0);f.silent();
        f.swipe(3,-350,0);f.packet(9,3,3);
        f.swipe(4,350,0);f.packet(9,4,4);
        f.page.wireless=false;f.cap();f.swipe(5,350,0);f.silent();
        f.swipe(4,0,-320);f.packet(9,1,4);
        check(f.input.open(false));f.input.shortcut(14);f.silent();f.input.shortcut(1);f.packet(10,1,1);
        f=new FiveInputTests();f.page.rendered=false;f.cap();f.page.rendered=true;check(f.input.fiveMode()<0);
        f.input.fiveNotice(1,2,0,0,0);f.input.fiveNotice(1,1,2,0,0);f.input.fiveNotice(1,1,0,0,14);
        f.input.fiveNotice(1,1,0,1,14);f.input.fiveNotice(0,1,0,0,0);check(f.input.fiveMode()<0);
        f.input.stop();f.cap();check(f.input.fiveMode()<0);f.master(8191);check(f.input.fiveMode()==0);
        f.swipe(5,-350,0);f.packet(9,3,5);f.swipe(5,350,0);f.packet(9,4,5);
        f.swipe(5,0,-350);f.packet(9,1,5);f.swipe(5,0,350);f.silent();f.shortcuts();
        for(int i=1;i<=8;i++){
            f.input.fiveNotice(1,1,1,i,16);
            check(f.input.fiveMode()==1&&f.input.deck.lastResult==i&&f.input.deck.lastItem==16);
        }
        f.input.fiveNotice(1,1,0,9,16);f.input.fiveNotice(1,1,0,1,13);check(f.input.fiveMode()==1);
        f.master(0);check(!f.input.armed()&&f.input.fiveMode()<0);
        f.master(8191);check(f.input.fiveMode()<0);f.cap();check(f.input.fiveMode()==0);
        f.page.sequence++;f.master(8191);f.swipe(5,-350,0);f.silent();
        f.input.fiveNotice(1,1,0,0,0);check(f.input.fiveMode()<0);
        f.cap();check(f.input.fiveMode()==0);
        f.input.stop();check(f.input.fiveMode()<0);
        f.page.sequence++;f.page.rendered=f.page.showing=false;
        f.cap();f.master(8191);f.input.fiveNotice(f.page.sequence,1,1,1,16);
        check(f.input.fiveMode()<0);f.input.rendered(f.page.sequence);check(f.input.fiveMode()<0);
        f.page.rendered=f.page.showing=true;f.input.rendered(f.page.sequence);
        check(f.input.fiveMode()==1&&f.input.deck.lastItem==16);f.swipe(5,0,-280);f.packet(9,1,5);
        f.input.stop();f.page.sequence++;f.page.rendered=f.page.showing=false;
        f.master(8191);f.cap();f.master(0);f.master(8191);
        f.page.rendered=f.page.showing=true;f.input.rendered(f.page.sequence);
        check(f.input.fiveMode()<0);
        System.out.println("PASS packet shape, both negotiation orders, missing or stale capability, USB, legacy peers, results and master switch");

        for(int kind=0;kind<11;kind++){
            f=new FiveInputTests();f.cap();f.down(5);
            if(kind==0)f.page.full=false;
            if(kind==1)f.page.focus=false;
            if(kind==2)f.master(0);
            if(kind==3)f.input.fiveNotice(1,1,1,1,16);
            if(kind==4)f.page.sequence++;
            if(kind==5)f.page.trial=new NativeTouch();
            if(kind==6)f.page.rendered=false;
            if(kind>=7){
                MotionEvent e=new MotionEvent(2,5,130,-150,0);
                if(kind==7)e.flags=MotionEvent.FLAG_WINDOW_IS_OBSCURED;
                if(kind==8)e.source=InputDevice.SOURCE_MOUSE;
                if(kind==9)e.tool=2;
                if(kind==10)e.replaced=true;
                f.input.touch(e,false);
            }
            f.lift(5,-350,0);f.silent();
        }
        f=new FiveInputTests();f.cap();f.swipe(6,-350,0);f.silent();
        f.down(5);f.sample(3,5,180,-300,0);f.silent();
        f.down(5);f.sample(6,5,180,-300,0);
        MotionEvent replacement=new MotionEvent(6,4,190,-300,0);replacement.replaced=true;
        f.input.touch(replacement,false);f.lift(3,-300,0);f.silent();
        f.input.open(true);f.swipe(5,-350,0);check(f.input.deck.lastShape==3);f.silent();
        f.input.shortcut(14);f.silent();
        f.input.touch(new MotionEvent(0,1,1,0,0),false);f.silent();
        f.input.back();f.shortcuts();
        System.out.println("PASS cancelled, obscured, additional and recycled pointers, non-finger sources, focus loss, detector isolation and fallback. "+checks+" checks");
    }
}
