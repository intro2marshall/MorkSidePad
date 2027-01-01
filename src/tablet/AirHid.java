package local.padside.touch;

import android.bluetooth.*;
import android.os.Handler;
import android.os.Looper;
import android.view.MotionEvent;
import android.view.View;
import java.io.InputStream;

// User-initiated, foreground-only HID for a live AirPlay session. Do not
// launch a scan, accept arbitrary hosts, auto-pair, or reuse USB trust.
final class AirHid {
    private final AirActivity page;
    private final BluetoothAdapter adapter;
    private final BluetoothDevice peer;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private BluetoothHidDevice hid;
    private boolean registering,registered,ready,closed,active,inGesture;
    private final ContactFrame frame=new ContactFrame();
    private final int[] keys=new int[ContactFrame.SLOTS],x=new int[ContactFrame.SLOTS],y=new int[ContactFrame.SLOTS];
    private ReportPump pump;
    private boolean move;
    private final Runnable timeout=()->lost(ready?"确认已超时，请重新关联。":"未能连上这台 Mac 的蓝牙。请核对配对和连接状态。");
    AirHid(AirActivity page,BluetoothAdapter adapter,BluetoothDevice peer){
        this.page=page;this.adapter=adapter;this.peer=peer;
    }
    boolean activated(){return active;}
    private boolean current(){return !closed&&page.receiving(this);}
    private boolean enabled(){return current()&&active&&ready&&page.videoActive()&&page.hasWindowFocus();}
    boolean continuous(){return active&&peerReady();}
    private boolean peerReady(){
        if(!current()||!ready||!registered||hid==null)return false;
        try{
            java.util.List<BluetoothDevice> online=hid.getConnectedDevices();
            return adapter.isEnabled()&&peer.getBondState()==BluetoothDevice.BOND_BONDED&&
                online.size()==1&&peer.equals(online.get(0))&&hid.getConnectionState(peer)==BluetoothProfile.STATE_CONNECTED;
        }catch(RuntimeException lost){return false;}
    }
    void start(){
        if(!current())return;
        try{
            if(!adapter.isEnabled()||peer.getBondState()!=BluetoothDevice.BOND_BONDED){
                lost("请选择已配对的电脑。");return;
            }
            ui.postDelayed(timeout,18000);
            if(!adapter.getProfileProxy(page,listener,BluetoothProfile.HID_DEVICE))lost("平板不支持蓝牙输入设备模式。");
        }catch(RuntimeException e){lost("请检查附近设备权限和蓝牙。");}
    }
    private void lost(String reason){
        if(closed)return;
        close();page.disconnected(this,reason);
    }
    private void dispose(BluetoothProfile proxy){
        if(proxy!=null)try{adapter.closeProfileProxy(BluetoothProfile.HID_DEVICE,proxy);}catch(RuntimeException ignored){}
    }
    private final BluetoothProfile.ServiceListener listener=new BluetoothProfile.ServiceListener(){
        @Override public void onServiceConnected(int kind,BluetoothProfile proxy){
            if(kind!=BluetoothProfile.HID_DEVICE||!current()||hid!=null){dispose(proxy);return;}
            hid=(BluetoothHidDevice)proxy;
            try{
                byte[] descriptor;
                try(InputStream raw=page.getResources().openRawResource(R.raw.padside_touch)){
                    java.io.ByteArrayOutputStream buf=new java.io.ByteArrayOutputStream();
                    byte[] block=new byte[512];
                    for(int n;(n=raw.read(block))!=-1;)buf.write(block,0,n);
                    descriptor=buf.toByteArray();
                }
                if(descriptor.length==0||descriptor.length+6>255)throw new IllegalStateException();
                BluetoothHidDeviceAppSdpSettings config=new BluetoothHidDeviceAppSdpSettings(
                    "PadSide Touch","PadSide direct touch","PadSide",
                    BluetoothHidDevice.SUBCLASS2_DIGITIZER_TABLET,descriptor);
                BluetoothHidDeviceAppQosSettings out=new BluetoothHidDeviceAppQosSettings(
                    BluetoothHidDeviceAppQosSettings.SERVICE_BEST_EFFORT,8000,64,16000,6500,
                    BluetoothHidDeviceAppQosSettings.MAX);
                try{registering=hid.registerApp(config,null,out,page.getMainExecutor(),callback);}
                catch(IllegalArgumentException ignored){registering=false;}
                if(!registering)registering=hid.registerApp(config,null,null,page.getMainExecutor(),callback);
                if(!registering)lost("蓝牙输入设备正忙，请停止其他蓝牙输入应用。");
            }catch(Exception e){lost("蓝牙输入设备无法启动。");}
        }
        @Override public void onServiceDisconnected(int kind){lost("蓝牙服务已断开。");}
    };
    private final BluetoothHidDevice.Callback callback=new BluetoothHidDevice.Callback(){
        @Override public void onAppStatusChanged(BluetoothDevice plugged,boolean ok){
            if(!current())return;
            if(!ok||hid==null){lost("平板已退出蓝牙输入。");return;}
            registered=true;
            try{
                if(plugged!=null&&!peer.equals(plugged)){lost("另有电脑占用了蓝牙输入。");return;}
                for(BluetoothDevice d:hid.getConnectedDevices())if(!peer.equals(d)){
                    lost("已有其他电脑连接，未发送触控。");return;
                }
                int state=hid.getConnectionState(peer);
                if(state==BluetoothProfile.STATE_CONNECTED)connected();
                else if(state==BluetoothProfile.STATE_DISCONNECTED&&!hid.connect(peer))lost("这台电脑未接受蓝牙连接。");
            }catch(RuntimeException e){lost("连接指定电脑失败。");}
        }
        @Override public void onConnectionStateChanged(BluetoothDevice d,int state){
            if(!current())return;
            if(!peer.equals(d)){
                if(state==BluetoothProfile.STATE_CONNECTED)lost("检测到其他电脑，触控已停止。");
                return;
            }
            if(state==BluetoothProfile.STATE_CONNECTED&&registered)connected();
            if(state==BluetoothProfile.STATE_DISCONNECTING||state==BluetoothProfile.STATE_DISCONNECTED)lost("蓝牙连接已断开。");
        }
        @Override public void onVirtualCableUnplug(BluetoothDevice d){if(peer.equals(d))lost("蓝牙已断开。");}
        @Override public void onGetReport(BluetoothDevice d,byte type,byte id,int size){
            if(!current()||!peer.equals(d)||hid==null)return;
            try{
                if(type==BluetoothHidDevice.REPORT_TYPE_INPUT&&id==ContactFrame.INPUT)
                    hid.replyReport(d,type,id,ContactFrame.empty());
                else hid.reportError(d,BluetoothHidDevice.ERROR_RSP_INVALID_RPT_ID);
            }catch(RuntimeException e){lost("蓝牙报告读取失败。");}
        }
        @Override public void onSetReport(BluetoothDevice d,byte t,byte id,byte[] data){
            if(!current()||!peer.equals(d)||hid==null)return;
            try{hid.reportError(d,BluetoothHidDevice.ERROR_RSP_UNSUPPORTED_REQ);}
            catch(RuntimeException e){lost("蓝牙协议已断开。");}
        }
    };
    private void connected(){
        if(!current()||ready)return;
        ui.removeCallbacks(timeout);
        ready=true;
        ui.postDelayed(timeout,90000);
        page.connected(this);
    }
    void enable(){
        if(active||!peerReady())return;
        final BluetoothHidDevice controller=hid;
        final Runnable failure=()->ui.post(()->lost("蓝牙触控发送中断。"));
        ui.removeCallbacks(timeout);
        pump=new ReportPump(p->controller.sendReport(peer,ContactFrame.INPUT,p),failure);
        active=true;
    }
    private boolean emit(byte[] data){return pump!=null&&pump.offer(data,move);}
    void cancel(){
        inGesture=false;move=false;
        if(pump!=null){pump.discardMotion();if(!frame.cancel(this::emit)&&!closed)lost("触控已停止。");}
    }
    void close(){
        if(closed)return;
        closed=true;active=false;ui.removeCallbacksAndMessages(null);
        cancel();
        if(pump!=null){pump.finish();pump=null;}
        if(hid!=null){
            if(registered)try{hid.disconnect(peer);}catch(RuntimeException ignored){}
            if(registering)try{hid.unregisterApp();}catch(RuntimeException ignored){}
            dispose(hid);hid=null;
        }
    }
    boolean touch(View v,MotionEvent e){
        int a=e.getActionMasked(),n=e.getPointerCount(),w=v.getWidth(),h=v.getHeight();
        if(!enabled()||n<1||n>ContactFrame.SLOTS||w<=0||h<=0||
           (e.getFlags()&(MotionEvent.FLAG_CANCELED|MotionEvent.FLAG_WINDOW_IS_OBSCURED|MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED))!=0||
           (a!=MotionEvent.ACTION_DOWN&&a!=MotionEvent.ACTION_MOVE&&a!=MotionEvent.ACTION_UP&&
            a!=MotionEvent.ACTION_POINTER_DOWN&&a!=MotionEvent.ACTION_POINTER_UP)){cancel();return true;}
        if(a==MotionEvent.ACTION_DOWN){
            cancel();
            if(!enabled()||n!=1)return true;
            inGesture=true;v.requestUnbufferedDispatch(e);
        }
        if(!inGesture)return true;
        int lifted=(a==MotionEvent.ACTION_UP||a==MotionEvent.ACTION_POINTER_UP)?e.getActionIndex():-1;
        int k=0;
        try{
            for(int i=0;i<n;i++){
                if(e.getToolType(i)!=MotionEvent.TOOL_TYPE_FINGER){cancel();return true;}
                int px=ContactFrame.scale(e.getX(i),w),py=ContactFrame.scale(e.getY(i),h);
                if(i==lifted)frame.beforeLift(e.getPointerId(i),px,py);
                else{keys[k]=e.getPointerId(i);x[k]=px;y[k]=py;k++;}
            }
        }catch(IllegalArgumentException ex){cancel();return true;}
        move=a==MotionEvent.ACTION_MOVE;
        boolean ok=frame.snapshot(k,keys,x,y,this::emit);
        move=false;
        if(!ok)lost("触控发送过快，已安全停止。");
        if(a==MotionEvent.ACTION_UP)inGesture=false;
        return true;
    }
}
