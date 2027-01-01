package local.padside.touch;

import android.view.*;
import android.view.inputmethod.*;
import android.widget.*;
import java.nio.charset.StandardCharsets;

/** The Mac selects an input method only after a verified finger tap.
 * The Android IME path sends committed edits without a second form. */
final class PadEditor {
    static final byte[] CAPABILITY="PSIME001".getBytes(StandardCharsets.US_ASCII);
    private final DisplayActivity owner;
    final USBEditor usb;
    private final InlineInput input;
    private final FingerTap tap=new FingerTap();
    private final KeyboardRegion.Gesture keyboardGesture=new KeyboardRegion.Gesture();
    private final float slop;
    private int next,ticket,epoch=-1,capable=-1;
    private boolean imeVisible;
    private int editSerial;
    private final Runnable timeout=()->{if(ticket!=0)close(true);};

    PadEditor(DisplayActivity owner,FrameLayout root){
        this.owner=owner;usb=new USBEditor(owner,this);
        slop=Math.max(8,ViewConfiguration.get(owner).getScaledTouchSlop()*1.35f);
        input=new InlineInput(owner);
        root.addView(input,new FrameLayout.LayoutParams(1,1,Gravity.TOP|Gravity.START));
        root.setOnApplyWindowInsetsListener((v,insets)->{
            boolean visible=insets.isVisible(WindowInsets.Type.ime());
            if(visible()){
                if(!visible&&imeVisible)close(true);
                imeVisible=visible;
            }
            return insets;
        });
    }
    private void notice(String text){Toast.makeText(owner,text,Toast.LENGTH_SHORT).show();}
    void enable(int link){if(link==owner.sequence)capable=link;}
    void reset(){
        capable=-1;
        tap.cancel();
        close(false);
        usb.stop();
    }
    void mouse(){
        tap.cancel();
        if(ticket!=0)close(true);
    }
    boolean visible(){return input.getVisibility()==View.VISIBLE;}
    private boolean connected(){
        return owner.touchReady()&&owner.showing&&owner.alive&&
            (owner.isWireless()?capable==owner.sequence:usb.ready());
    }
    private boolean send(byte[] bytes){
        if(epoch!=owner.sequence||!connected())return false;
        if(owner.isWireless())return owner.offerControl(bytes,epoch);
        return usb.send(bytes);
    }
    // Reserve the entire contact starting in the keyboard. Never send a
    // second copy via HID or the regular USB pointer stream, even on release.
    int reserved(MotionEvent e){
        int action=e.getActionMasked();
        boolean down=action==MotionEvent.ACTION_DOWN;
        int origin=0;
        if(down&&!owner.isWireless()&&owner.canvas.getHeight()>0)
            origin=usb.keyboardAt(DisplayActivity.norm(e.getY(),owner.canvas.getHeight()));
        return keyboardGesture.route(down,action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL,origin);
    }
    void contact(MotionEvent e,boolean allowed,int board){
        int action=e.getActionMasked();
        if(action==MotionEvent.ACTION_DOWN)mouse();
        if(!allowed||!connected()){tap.cancel();return;}
        boolean finger=e.isFromSource(InputDevice.SOURCE_TOUCHSCREEN)&&!e.isFromSource(InputDevice.SOURCE_MOUSE)
            &&e.getPointerCount()==1&&e.getToolType(0)==MotionEvent.TOOL_TYPE_FINGER
            &&(e.getFlags()&(MotionEvent.FLAG_CANCELED|MotionEvent.FLAG_WINDOW_IS_OBSCURED|
                              MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED))==0;
        long t=e.getEventTime();
        float x=e.getX(),y=e.getY();
        if(action==MotionEvent.ACTION_DOWN){tap.down(finger,t,x,y);return;}
        if(action!=MotionEvent.ACTION_MOVE&&action!=MotionEvent.ACTION_UP){tap.cancel();return;}
        for(int i=0;i<e.getHistorySize();i++)
            tap.move(finger,e.getHistoricalEventTime(i),e.getHistoricalX(i),e.getHistoricalY(i),slop);
        if(action==MotionEvent.ACTION_MOVE){tap.move(finger,t,x,y,slop);return;}
        if(!tap.up(finger,t,x,y,slop)||!owner.hasWindowFocus())return;
        epoch=owner.sequence;
        if(++next==0)next=1;
        ticket=next;
        java.nio.ByteBuffer request=DisplayActivity.message(board==0?7:11,board==0?8:12).putInt(ticket)
                .putShort((short)DisplayActivity.norm(x,owner.canvas.getWidth()))
                .putShort((short)DisplayActivity.norm(y,owner.canvas.getHeight()));
        if(board!=0){
            if(owner.isWireless()||!usb.ready()){close(false);return;}
            request.putInt(board);
        }
        if(!send(request.array())){close(false);return;}
        owner.ui.postDelayed(timeout,1800);
    }
    void reply(int link,int id,int code){
        if(id!=ticket||id==0||epoch!=link||epoch!=owner.sequence||!connected())return;
        if(code==4&&!visible()&&owner.hasWindowFocus()){
            owner.ui.removeCallbacks(timeout);
            imeVisible=false;
            editSerial=0;
            input.open((kind,value)->edit(id,kind,value));
            input.requestApplyInsets();
            input.post(()->showIme(id,false));
            // On a cold start Android may bind the input method after focus
            // reaches this editor. Retry once, never after Back or mouse use.
            input.postDelayed(()->{
                if(ticket==id&&!imeVisible)showIme(id,true);
            },380);
        }else{
            if(code==3)notice("输入焦点已变化，请重新轻点输入框");
            close(false);
        }
    }
    private void showIme(int id,boolean explicit){
        if(id==0||ticket!=id||!visible()||!connected()||
           !input.hasFocus()||!owner.hasWindowFocus())return;
        WindowInsetsController controller=owner.getWindow().getInsetsController();
        if(controller!=null)controller.show(WindowInsets.Type.ime());
        if(controller==null||explicit)
            owner.getSystemService(InputMethodManager.class).showSoftInput(input,0);
    }
    private boolean edit(int id,int kind,String value){
        if(ticket!=id||!visible()||!connected()||!owner.hasWindowFocus()||!input.hasFocus())return false;
        byte[] data=value.getBytes(StandardCharsets.UTF_8);
        if((kind==0)!=(data.length>0)||data.length>4096||kind<0||kind>4)return false;
        if(!send(DisplayActivity.message(13,data.length+9).putInt(ticket).putInt(++editSerial)
                    .put((byte)kind).put(data).array())){
            notice("连接已变化，请重新轻点输入框");close(false);return false;
        }
        return true;
    }
    void close(boolean notify){
        owner.ui.removeCallbacks(timeout);
        if(notify&&ticket!=0)send(DisplayActivity.message(9,4).putInt(ticket).array());
        ticket=0;editSerial=0;epoch=-1;imeVisible=false;
        if(!visible())return;
        input.close();
        owner.getSystemService(InputMethodManager.class).hideSoftInputFromWindow(input.getWindowToken(),0);
        owner.canvas.requestFocus();
    }
}
