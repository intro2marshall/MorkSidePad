package local.padside.touch;

import android.content.Context;
import android.content.SharedPreferences;
import android.net.*;
import android.net.nsd.*;
import android.os.*;
import android.view.Surface;
import java.io.File;
import java.security.SecureRandom;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;
import io.github.seancheung.airplayer.bridge.RaopCallbackHandler;

// The UI and the optional standby service share one native listener in :airplay.
// Serialize native lifetimes across owners, including quick close/reopen cycles.
final class AirSession implements RaopCallbackHandler {
    static final String NAME=PanelProfile.airName(DisplayCaps.product());
    private final PanelProfile panel;
    private final Context app;
    private final Handler main=new Handler(Looper.getMainLooper());
    private static final ExecutorService serial=Executors.newSingleThreadExecutor();
    private volatile AirActivity page;
    private final AirStandby background;
    private final AirFrameQueue startup=new AirFrameQueue();
    private volatile boolean offered,departed;
    private volatile boolean notified;
    private volatile long packets;
    private volatile boolean checkingClose;
    private volatile boolean cleanDeparture,networkError;
    private final NsdManager nsd;
    private final ConnectivityManager network;
    private Network wifi;
    private Surface surface;
    private volatile AirPicture picture;
    private volatile boolean resetting;
    private volatile int generation;
    private final Registration air=new Registration(), audio=new Registration();
    private boolean networkWatching;
    private volatile boolean stopped;
    private NativeBridge api;
    private long handle;
    private boolean running;
    private volatile int controlPort;
    private volatile AirContinuity.Route route;
    private int snapshots;
    private volatile AirClients clients;
    AirContinuity.Route route(){
        return !departed&&!checkingClose&&clients!=null&&clients.sameSender()?route:null;
    }
    boolean remembers(){return clients!=null&&clients.hasClients();}
    // Called solely by the native receiver on its authentication thread.
    public boolean airClient(byte[] digest,boolean registering){
        if(stopped||resetting||departed||clients==null)return false;
        if(background!=null&&registering){
            clients.challenged();
            fail("请在平板上打开接收页完成首次配对。");return false;
        }
        boolean ok=clients.client(digest,registering);
        if(background!=null&&!ok){clients.challenged();reject();}
        if(ok)android.util.Log.i("PadSideAir",registering?"sender registered":"sender recognized");
        return ok;
    }
    private void pictureReady(int w,int h,boolean hevc){
        if(background!=null&&(!trusted()||!AirStandby.unlocked(app)||!route.same(AirEndpoint.current(wifi,controlPort)))){
            fail("无法验证本次投屏。");return;
        }
        if(clients!=null&&clients.picture()){
            serial.execute(()->{
                if(clients.save())android.util.Log.i("PadSideAir","sender saved");
                else main.post(()->{if(!stopped)page.unsaved();});
            });
        }
        page.frame(w,h,hevc);
    }
    private AirSession(Context context,AirStandby service){
        app=context.getApplicationContext();background=service;
        panel=DisplayCaps.panel(app);
        if(panel!=null)startup.fallback(panel.width,panel.height);
        nsd=app.getSystemService(NsdManager.class);
        network=app.getSystemService(ConnectivityManager.class);
    }
    AirSession(AirStandby service){this(service,service);}
    AirSession(AirActivity page,Surface surface){
        this((Context)page,(AirStandby)null);
        this.page=page;this.surface=surface;picture=decoder(generation);
    }
    private boolean trusted(){
        return !stopped&&!departed&&clients!=null&&clients.recognized()&&route!=null;
    }
    boolean checkingRoute(){return checkingClose;}
    boolean incoming(){return notified||offered;}
    boolean wakeReady(){return claimable()&&startup.ready();}
    boolean claimable(){
        return page==null&&!checkingClose&&offered&&trusted()&&
            wifi.equals(network.getActiveNetwork())&&route.same(AirEndpoint.current(wifi,controlPort));
    }
    void attach(AirActivity target,Surface output){
        surface=output;page=target;
        serial.execute(()->{synchronized(startup){deliver();}});
    }
    // Called only off the main thread while holding startup. The sender can
    // replace the video format between the notification and Activity creation.
    // A claim remains valid while we wait for the next complete keyframe.
    private void deliver(){
        if(page==null||picture!=null||!trusted()||!startup.ready())return;
        AirPicture next=decoder(generation);
        startup.drain(new AirFrameQueue.Sink(){
            public void size(int w,int h){next.size(w,h);}
            public void frame(byte[] data,boolean h265){if(!stopped&&!departed)next.frame(data,h265);}
        });
        picture=next;
    }
    private boolean active(int id){return !stopped&&!resetting&&id==generation;}
    private AirPicture decoder(int id){
        AirPicture decoder=new AirPicture(surface,new AirPicture.Events(){
            public void frame(int w,int h,boolean hevc){if(active(id))pictureReady(w,h,hevc);}
            public void inputRate(double fps,int hz){if(active(id))page.inputRate(fps,hz);}
            public boolean pacing(){return active(id)&&page.pacing();}
            public void error(){if(active(id))page.error();}
        });
        if(panel!=null)decoder.panel(panel.width,panel.height,panel.fps);
        return decoder;
    }
    private final ConnectivityManager.NetworkCallback watcher=new ConnectivityManager.NetworkCallback(){
        @Override public void onLost(Network n){if(n.equals(wifi)){networkError=true;fail("Wi-Fi 已断开，请重新连接。");}}
        @Override public void onAvailable(Network n){if(!n.equals(wifi)){networkError=true;fail("网络已切换，请重新连接。");}}
    };
    void start(){
        try{
            wifi=network.getActiveNetwork();
            NetworkCapabilities caps=network.getNetworkCapabilities(wifi);
            if(wifi==null||caps==null||!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)){
                fail("请先连接与 Mac 相同的 Wi-Fi。");return;
            }
            network.registerDefaultNetworkCallback(watcher,main);
            networkWatching=true;
            serial.execute(this::listen);
        }catch(RuntimeException e){fail("无法使用当前 Wi-Fi。");}
    }
    // A new random local identifier is unrelated to the hardware address
    // and to the saved padside pair. Never print credentials or network data.
    private byte[] identity(){
        SharedPreferences prefs=app.getSharedPreferences("air-display",Context.MODE_PRIVATE);
        long local=prefs.getLong("receiver",0);
        if(local==0){
            local=new SecureRandom().nextLong();
            prefs.edit().putLong("receiver",local).apply();
        }
        byte[] address=new byte[6];
        for(int i=0;i<6;i++)address[i]=(byte)(local>>>(8*i));
        address[0]=(byte)((address[0]&0xfc)|2);
        return address;
    }
    private void listen(){
        if(stopped)return;
        try{
            api=NativeBridge.INSTANCE;
            File state=new File(app.getNoBackupFilesDir(),"air-display");
            if(!state.isDirectory()&&!state.mkdirs())throw new IllegalStateException();
            clients=new AirClients(state);
            if(panel==null){fail("无法获取显示器模式，请回到全屏后重试。");return;}
            handle=api.nativeInit(this,identity(),NAME,new File(state,"receiver.pem").getPath(),
                panel.width,panel.height,panel.fps);
            if(handle==0)throw new IllegalStateException();
            if(stopped)return;
            int port=api.nativeStart(handle,7000);
            if(port<=0||port>65535)throw new IllegalStateException();
            controlPort=port;
            running=true;
            NsdServiceInfo screen=record(NAME,"_airplay._tcp",port,api.nativeRecords(handle,false));
            NsdServiceInfo sound=record(api.nativeGetRaopServiceName(handle),"_raop._tcp",port,api.nativeRecords(handle,true));
            main.post(()->{
                if(stopped)return;
                try{audio.publish(sound);air.publish(screen);}
                catch(RuntimeException ex){fail("无法在这个网络上发布 AirPlay。");}
            });
        }catch(LinkageError|RuntimeException e){fail("AirPlay 接收器未能启动，请返回后再试。");}
    }
    private NsdServiceInfo record(String name,String type,int port,String[] entries){
        if(name==null||entries==null||entries.length==0||entries.length%2!=0)throw new IllegalStateException();
        NsdServiceInfo r=new NsdServiceInfo();
        r.setServiceName(name);r.setServiceType(type);r.setPort(port);
        if(Build.VERSION.SDK_INT>=33)r.setNetwork(wifi);
        for(int i=0;i<entries.length;i+=2)r.setAttribute(entries[i],entries[i+1]);
        return r;
    }
    private final class Registration implements NsdManager.RegistrationListener {
        private boolean pending;
        private String actual;
        void publish(NsdServiceInfo info){
            nsd.registerService(info,NsdManager.PROTOCOL_DNS_SD,this);pending=true;
        }
        void remove(){
            if(pending){
                try{nsd.unregisterService(this);}catch(RuntimeException ignored){}
                pending=false;
            }
        }
        @Override public void onServiceRegistered(NsdServiceInfo r){
            main.post(()->{
                if(stopped){remove();return;}
                actual=r.getServiceName();
                if(air.actual!=null&&audio.actual!=null){
                    if(page!=null)page.ready(air.actual);
                    else background.ready(AirSession.this);
                }
            });
        }
        @Override public void onRegistrationFailed(NsdServiceInfo info,int code){fail("局域网发现失败，请检查网络后重试。");}
        @Override public void onServiceUnregistered(NsdServiceInfo info){}
        @Override public void onUnregistrationFailed(NsdServiceInfo info,int code){}
    }
    private void fail(String text){main.post(()->{
        if(stopped)return;
        if(page!=null)page.fail(text);else background.lost(this,text);
    });}
    // Quiesce the old callbacks off the UI thread. Keep the foreground
    // receiver, but discard every old frame, route and pending challenge.
    void standby(Runnable ready){
        if(stopped||resetting)return;
        resetting=true;
        int id=++generation;
        serial.execute(()->{
            if(stopped)return;
            try{
                if(!running||handle==0)throw new IllegalStateException();
                api.nativeStop(handle);
                running=false;
                picture.close();
                route=null;snapshots=0;
                clients.next();
                if(stopped)return;
                picture=decoder(id);
                int port=api.nativeStart(handle,controlPort);
                running=port>0;
                if(!running||port!=controlPort)throw new IllegalStateException();
                resetting=false;
                main.post(()->{if(active(id))ready.run();});
            }catch(LinkageError|RuntimeException failure){
                fail("接收器无法继续等待，请返回后重新连接。");
            }
        });
    }
    void close(){close(false);}
    void close(boolean forget){
        if(stopped)return;
        stopped=true;
        if(networkWatching)try{network.unregisterNetworkCallback(watcher);}catch(RuntimeException ignored){}
        air.remove();audio.remove();
        serial.execute(()->{
            startup.clear();
            if(picture!=null)picture.close();
            if(handle!=0){
                try{if(running)api.nativeStop(handle);}
                finally{api.nativeDestroy(handle);handle=0;}
            }
            if(forget){
                boolean removed=clients!=null&&clients.forget();
                main.post(()->page.forgotten(removed));
            }
        });
    }
    @Override public void onVideoData(byte[] data,long time,boolean h265){
        int id=generation;
        if(!active(id))return;
        if(route==null&&snapshots<3&&controlPort>0){
            snapshots++;
            route=AirEndpoint.current(wifi,controlPort);
            if(route!=null||snapshots==3)android.util.Log.i("PadSideAir",route==null?"route unavailable":"route matched");
        }
        if(!active(id))return;
        if(background!=null){
            if(clients==null||!clients.recognized()||departed){reject();return;}
            if(route==null&&snapshots>=3){reject();return;}
            packets++;
        }
        AirPicture live=picture;
        if(live!=null){live.frame(data,h265);return;}
        synchronized(startup){
            if(stopped||departed)return;
            if(picture!=null){picture.frame(data,h265);return;}
            if(!notified){
                notified=true;
                main.post(()->{if(active(id)&&page==null)background.receiving(this);});
            }
            if(!startup.offer(data,h265)||route==null)return;
            if(page!=null){deliver();return;}
            if(!offered){
                offered=true;
                main.post(()->{if(active(id)&&page==null)background.offer(this);});
            }
        }
    }
    private void reject(){
        if(departed)return;
        departed=true;fail("请在平板上打开接收页，核对投屏设备。");
    }
    @Override public void onVideoSize(float srcW,float srcH,float w,float h){
        if(stopped||resetting)return;
        int width=Math.round(w),height=Math.round(h);
        synchronized(startup){
            if(picture!=null)picture.size(width,height);else startup.size(width,height);
        }
    }
    @Override public void onDisplayPin(String pin){
        int id=generation;
        if(!active(id)||pin==null||!pin.matches("[0-9]{4,8}"))return;
        clients.challenged();
        if(background!=null){reject();return;}
        main.post(()->{if(active(id))page.pair(pin);});
    }
    @Override public void onConnectionInit(){}
    private void departed(){
        int id=generation;
        if(!active(id))return;
        if(background!=null){
            // Discovery probes can disconnect without supplying any video.
            if(!notified&&!offered&&clients!=null&&!clients.recognized())return;
            departed=true;
        }
        main.post(()->{
            if(!active(id))return;
            if(page!=null)page.senderLeft();else background.lost(this,null);
        });
    }
    @Override public void onConnectionDestroy(){
        if(background==null||route==null||!notified){departed();return;}
        if(stopped||departed||checkingClose)return;
        // Native reports the loss of ANY control socket, including a probe,
        // before closing the descriptor. Suspend input until a later frame
        // and the same unique live endpoint both confirm the original stream.
        checkingClose=true;
        long before=packets;
        main.postDelayed(()->{
            if(stopped||departed)return;
            if(packets!=before&&trusted()&&route.same(AirEndpoint.current(wifi,controlPort))){
                checkingClose=false;
            }else{
                cleanDeparture=packets==before&&page!=null&&trusted()&&clients.sameSender();
                departed();
            }
        },180);
    }
    // Only a quiet, closed control route on the original Wi-Fi may qualify.
    // The receiver does not distinguish a powered-off Mac from a normal exit.
    boolean endedOnWifi(){
        return cleanDeparture&&!networkError&&!stopped&&departed&&wifi.equals(network.getActiveNetwork())
            &&AirEndpoint.absent(wifi,controlPort);
    }
    @Override public void onConnectionReset(int reason){networkError=true;departed();}
    // Display-only. No system volume changes, URL players or remote input.
    @Override public void onAudioData(byte[] d,int c,long t,int s){}
    @Override public void onAudioFormat(int c,int s,boolean screen){}
    @Override public void onVolumeChange(float v){}
    @Override public void onMetadata(byte[] d){}
    @Override public void onCoverArt(byte[] d){}
    @Override public void onProgress(long a,long b,long c){}
    @Override public void onDacpId(String d,String r){}
    @Override public void onAudioOnly(boolean b){}
    @Override public void onVideoPlay(String l,float p){}
    @Override public void onVideoScrub(float p){}
    @Override public void onVideoRate(float r){}
    @Override public void onVideoStop(){}
    @Override public double[] onVideoPlaybackInfo(){return new double[]{-1,-1,0,0,1,0,0,0,0};}
    @Override public float onVideoPlaylistRemove(){return -1;}
    @Override public void onPhoto(byte[] d,String k,String a,String t){}
}
