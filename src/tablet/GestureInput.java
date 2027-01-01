package local.padside.touch;

import android.view.InputDevice;
import android.view.MotionEvent;
import android.widget.FrameLayout;

// An owned multi-finger sequence never goes back through HID or the
// mouse path, even when HyperOS cancels it with fingers still on the glass.
final class GestureInput {
    private final DisplayActivity owner;
    final GestureDeck deck;
    private final TabletStroke stroke=new TabletStroke();
    private final int[] ids=new int[5];
    private final float[] x=new float[5],y=new float[5];
    private int stream=-1,mask,peak,started=-1,remaining;
    private int fiveStream=-1,mode=-1,fivePointers;
    private Runnable afterConfig,afterResult;
    private boolean taken,eligible,testing;
    private NativeTouch nativeAtStart;
    GestureInput(DisplayActivity owner,FrameLayout content){
        this.owner=owner;deck=new GestureDeck(owner,content,this);
    }
    boolean armed(){return stream==owner.sequence && mask!=0;}
    // PS5G and PSG1 may arrive in either order. Neither grants access alone.
    int fiveMode(){
        return armed()&&fiveStream==stream&&owner.trial==null&&owner.wirelessRendered(stream)?mode:-1;
    }
    private boolean fiveReady(){return fiveMode()>=0&&owner.canAdjustGestures();}
    private void forgetFive(){fiveStream=-1;mode=-1;}
    void rendered(int epoch){
        if(!owner.wirelessRendered(epoch))return;
        Runnable capability=afterConfig,reply=afterResult;
        afterConfig=afterResult=null;
        if(capability!=null)capability.run();
        if(reply!=null)reply.run();
    }
    void fiveNotice(int epoch,int version,int displayMode,int result,int item){
        if(version!=1||displayMode<0||displayMode>1||result<0||result>8||
           (result==0?item!=0:item<14||item>16)||epoch!=owner.sequence||
           !owner.isWireless()||!owner.foreground||owner.trial!=null)return;
        // The wireless connection is acknowledged once. Later decoder
        // configurations can announce PS5G before their first rendered frame.
        if(!owner.wirelessRendered(epoch)){
            if(!owner.showing){
                Runnable deferred=()->fiveNotice(epoch,version,displayMode,result,item);
                if(result==0)afterConfig=deferred;else afterResult=deferred;
            }
            return;
        }
        if(result==0){
            if(stream==epoch&&mask==0)return;
        }else if(fiveMode()<0)return;
        boolean changed=fiveStream!=epoch||mode!=displayMode;
        fiveStream=epoch;mode=displayMode;
        if(changed){
            stroke.breakPair();stroke.cancel();
            if(deck.open()&&armed())deck.show(mask,deck.detecting());
        }
        if(result>0&&ready())deck.fiveResult(result,item,displayMode);
    }
    private boolean ready(){
        return armed() && owner.foreground && owner.showing && owner.hasWindowFocus() &&
            (owner.isWireless()?owner.wirelessRendered(stream):owner.usbRendered()) &&
            (owner.trial==null||owner.trial.gestureReady());
    }
    void notice(int epoch,int actions,int result,int item){
        if(epoch!=owner.sequence||(actions&~8191)!=0||item>13||result>7)return;
        if(actions==0)afterConfig=afterResult=null;
        if(actions==0||fiveStream!=epoch)forgetFive();
        if(stream!=epoch||mask!=actions){
            stroke.breakPair();
            if(taken)stroke.cancel();
            if(stream!=epoch||actions==0){deck.close();deck.clearHint();}
            stream=epoch;mask=actions;
            if(deck.open())deck.show(mask,deck.detecting());
        }
        if(result==7){open(true);return;}
        if(!armed())return;
        if(result==2)deck.hint("请先点按副屏上要操作的窗口");
        if(result==3)deck.hint("当前应用或系统未提供此操作");
        if(result==4)deck.hint("这个方向没有绑定动作，可在 Mac 的「平板手势」中调整");
        if(result==5)deck.hint("触控暂不可用，请检查 Mac 的触控授权");
        if(result==6)deck.hint("请先松开键盘修饰键或鼠标按键");
    }
    void stop(){
        abort();stream=-1;mask=0;forgetFive();afterConfig=afterResult=null;
        deck.close();deck.clearHint();
    }
    void abort(){
        stroke.breakPair();end();
    }
    private void end(){
        stroke.cancel();eligible=false;taken=false;started=-1;nativeAtStart=null;
    }
    private void release(){
        owner.cancel();
        if(owner.trial!=null)owner.trial.releaseForGesture();
    }
    boolean open(boolean test){
        if(!ready()||!owner.canAdjustGestures())return false;
        release();abort();owner.hideEditor();
        deck.show(mask,test);return true;
    }
    boolean back(){
        if(deck.open()){deck.close();abort();return true;}
        return open(false);
    }
    void shortcut(int action){
        if(!deck.open()||deck.detecting()||!ready()||action<1||action>16)return;
        if(action>13?!fiveReady():(mask&(1<<(action-1)))==0)return;
        deck.close();abort();
        owner.sendGesture(stream,DisplayActivity.contact(10,1,32768,32768,action).array());
    }
    private boolean sample(MotionEvent e,int n,int w,int h){
        if(n<1||n>5||!e.isFromSource(InputDevice.SOURCE_TOUCHSCREEN)||
           e.isFromSource(InputDevice.SOURCE_MOUSE)||(e.getFlags()&(MotionEvent.FLAG_CANCELED|
           MotionEvent.FLAG_WINDOW_IS_OBSCURED|MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED))!=0)return false;
        for(int i=0;i<n;i++){
            if(e.getToolType(i)!=MotionEvent.TOOL_TYPE_FINGER)return false;
            ids[i]=e.getPointerId(i);x[i]=e.getX(i);y[i]=e.getY(i);
            if(!(x[i]>=0&&x[i]<w&&y[i]>=0&&y[i]<h))return false;
        }
        return true;
    }
    boolean touch(MotionEvent e,boolean test){
        if(test?!deck.detecting():deck.open())return true;
        int a=e.getActionMasked(),n=e.getPointerCount();
        int w=owner.canvas.getWidth(),h=owner.canvas.getHeight();
        long time=e.getEventTime();
        if(a==MotionEvent.ACTION_DOWN){
            end();testing=test;peak=remaining=1;
            started=stream;nativeAtStart=owner.trial;
            eligible=ready()&&n==1&&sample(e,n,w,h);
            fivePointers=0;
            stroke.begin(time,w,h,eligible&&fiveMode()>=0);
            if(test)deck.count(1);
            return test;
        }
        if(test!=testing||started!=stream||!eligible||nativeAtStart!=owner.trial){
            if(taken)stroke.cancel();
            stroke.breakPair();
            return test||taken;
        }
        if(n>peak){
            peak=n;
            if(test)deck.count(n);
        }
        if(!taken&&n>=3){
            taken=true;
            if(!test)release();
        }
        if(a==MotionEvent.ACTION_CANCEL){
            boolean consume=taken;
            if(test)deck.result(peak,0,true);
            abort();return test||consume;
        }
        if(!taken){
            if(a==MotionEvent.ACTION_UP){
                if(test)deck.result(peak,0,false);
                abort();
            }else if(a==MotionEvent.ACTION_POINTER_UP)stroke.cancel();
            else if(a==MotionEvent.ACTION_POINTER_DOWN){
                if(!sample(e,n,w,h)||n!=2)stroke.cancel();
                remaining=n;
            }
            return test;
        }
        if(!sample(e,n,w,h)||!ready())stroke.cancel();
        if(peak==5&&!stroke.invalid()){
            int live=0;
            for(int i=0;i<n;i++)live|=1<<ids[i];
            if(a==MotionEvent.ACTION_POINTER_DOWN&&n==5){
                if(!fiveReady())stroke.cancel();
                fivePointers=live;
            }
            if(live!=fivePointers||Integer.bitCount(live)!=n)stroke.cancel();
            if(a==MotionEvent.ACTION_POINTER_UP)fivePointers&=~(1<<ids[e.getActionIndex()]);
        }
        if(a==MotionEvent.ACTION_POINTER_DOWN){
            if(n!=remaining+1)stroke.cancel();
            remaining=n;stroke.join(n,time,ids,x,y);
        }else if(a==MotionEvent.ACTION_MOVE||a==MotionEvent.ACTION_POINTER_UP){
            if(n!=remaining)stroke.cancel();
            stroke.move(n,time,ids,x,y,a==MotionEvent.ACTION_POINTER_UP);
            if(a==MotionEvent.ACTION_POINTER_UP)remaining--;
        }else if(a==MotionEvent.ACTION_UP){
            if(n!=1||remaining!=1)stroke.cancel();
            boolean invalid=stroke.invalid();
            int code=stroke.finish(time);
            if(test)deck.result(peak,code,invalid);
            else if(code>0&&ready()&&(stroke.fingers()!=5||fiveReady()))owner.sendGesture(stream,DisplayActivity.contact(9,stroke.fingers(),
                DisplayActivity.norm(stroke.x(),w),DisplayActivity.norm(stroke.y(),h),code).array());
            end();
        }else stroke.cancel();
        return true;
    }
}
