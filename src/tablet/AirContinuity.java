package local.padside.touch;

import java.net.InetAddress;
import java.net.Inet6Address;

// Only for an explicitly activated, continuously connected Bluetooth HID.
// No pairing material, address or permission survives leaving this activity.
// The network tuple is an extra rejection test, never proof of a new host.
final class AirContinuity {
    static final long WINDOW_MS=180_000L;
    static final class Route {
        final long network;
        final InetAddress local,remote;
        Route(long network,InetAddress local,InetAddress remote){
            this.network=network;this.local=local;this.remote=remote;
        }
        // A Bonjour connection can use scoped IPv6 link-local addresses.
        // They only have meaning on this specific Wi-Fi network and interface.
        private static boolean unicast(InetAddress a){
            return a!=null&&!a.isAnyLocalAddress()&&!a.isLoopbackAddress()&&!a.isMulticastAddress();
        }
        private static int scope(InetAddress a){return a instanceof Inet6Address?((Inet6Address)a).getScopeId():0;}
        boolean valid(){
            return network!=0&&unicast(local)&&unicast(remote)&&!local.equals(remote)&&
                local.getAddress().length==remote.getAddress().length;
        }
        boolean same(Route other){
            return other!=null&&valid()&&network==other.network&&local.equals(other.local)&&remote.equals(other.remote)&&
                scope(local)==scope(other.local)&&scope(remote)==scope(other.remote);
        }
    }
    // Only a coarse cause is exposed to the UI. Do not log the sender or IP.
    enum Rejection {
        NONE(""), BLUETOOTH("蓝牙已断开"), EXPIRED("等待已超时"), DISPLAY("画面尺寸已变化"),
        SENDER("未能确认原来的投屏设备"), ROUTE("投屏网络路径已变化");
        final String reason;
        Rejection(String reason){this.reason=reason;}
    }
    private Route route;
    private int width,height;
    private long began;
    private boolean untilExit;
    boolean waiting(){return route!=null;}
    void clear(){route=null;width=height=0;began=0;untilExit=false;}
    // This explicit opt-in lasts for one wait on the same foreground page.
    void keepUntilExit(){if(waiting())untilExit=true;}
    boolean hold(Route original,boolean connected,int w,int h,long now){
        clear();
        if(!connected||original==null||!original.valid()||w<=h||h<=0||now<=0)return false;
        route=original;width=w;height=h;began=now;return true;
    }
    Rejection resumeResult(Route fresh,boolean connected,int w,int h,long now){
        try {
            if(!connected)return Rejection.BLUETOOTH;
            if(!waiting()||now<began||(!untilExit&&now-began>=WINDOW_MS))return Rejection.EXPIRED;
            if(width!=w||height!=h)return Rejection.DISPLAY;
            if(fresh==null||!fresh.valid())return Rejection.SENDER;
            return route.same(fresh)?Rejection.NONE:Rejection.ROUTE;
        }finally{clear();}
    }
    boolean resume(Route fresh,boolean connected,int w,int h,long now){
        return resumeResult(fresh,connected,w,h,now)==Rejection.NONE;
    }
}
