package local.padside.touch;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.Build;
import android.os.SystemClock;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.system.StructPollfd;
import android.view.View;
import android.view.ViewTreeObserver;
import java.io.Closeable;
import java.io.DataInputStream;
import java.io.IOException;
import java.net.BindException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.security.MessageDigest;
import java.security.PublicKey;
import java.util.List;
import java.util.ArrayList;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.FutureTask;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;

/** The user enables listening either locally or via the existing USB session.
 * This class owns only discovery and pending sockets, never an accepted video stream. */
final class LanEndpoint {
    private static final String ACTION="local.padside.touch.PAIR_LAN";
    private static final String CHECK_GESTURES="local.padside.touch.CHECK_GESTURES";
    private static final String CHECK_USB="local.padside.touch.CHECK_USB";
    private static final String RETURN_USB="local.padside.touch.RETURN_USB";
    private final DisplayActivity owner;
    private final LanPairStore store;
    private Attempt adding; // UI thread only
    private LanPairPrompt prompt;
    private WiredReturn returning;
    // A CHECK_USB following a wireless handoff must acknowledge this exact
    // transaction, even if the private socket's last receipt was lost.
    private String acceptedRoute;
    private int acceptedPort;
    private long acceptedUntil;
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final ScheduledThreadPoolExecutor expiry=new ScheduledThreadPoolExecutor(1);
    private volatile Attempt current;
    private volatile boolean resumed, focused;
    private final LanResume wake=new LanResume();
    private final Runnable expire=this::clearResume;
    private boolean requested, registered, destroyed;
    private int retries;
    private final Runnable reopen=()->{
        if(requested && resumed && focused && current==null && !destroyed && paired())open();
    };
    private View decor;

    LanEndpoint(DisplayActivity owner){
        this.owner=owner;
        store=new LanPairStore(owner);
        expiry.setRemoveOnCancelPolicy(true);
        expiry.setExecuteExistingDelayedTasksAfterShutdownPolicy(false);
    }

    // The service only keeps the screen-event receiver eligible while this
    // viewer is paused. Nothing listens for a wireless connection while locked.
    private final Runnable cancelWake=this::cancelFromNotification;
    private void cancelFromNotification(){
        owner.disableNextResume();
        clearResume();
    }
    private long returnUntil;
    private final Runnable backgroundCheck=this::openAfterUnlock;
    private final Runnable stopBackground=this::endBackground;
    private void endBackground(){
        Attempt a=current;
        if(!owner.foreground && a!=null && a.returnOnly && !a.broughtBack)clearResume();
    }
    private void openAfterUnlock(){
        if(!wake.pending() || returnUntil==0 || destroyed || !requested || !paired() ||
           SystemClock.elapsedRealtime()>=returnUntil || current!=null || !owner.canReturnLan())return;
        Attempt next=new Attempt(null,true);
        current=next;
        owner.ui.postDelayed(stopBackground,returnUntil-SystemClock.elapsedRealtime());
        worker.execute(next);
    }
    void screenOff(){
        abortReturn();
        if(pairing())lostForeground();
        if(returnUntil!=0 && !owner.screenUnlocked())clearResume();
    }
    void streamEnded(){
        if(returning!=null && !returning.matches())abortReturn();
        // Pause/surface loss can beat the screen-off decision and TLS flush.
        Object source=wake.generation();
        owner.ui.postDelayed(()->{
            if(destroyed || source!=wake.generation())return;
            if(!wake.pending())clearResume();
            else refreshResume();
        },700);
    }

    // Capture the generation when this authenticated video stream negotiates
    // unlock support. A late flush cannot revive a cancelled or replaced stream.
    Consumer<byte[]> lockSent(){
        Object source=wake.generation();
        int epoch=owner.sequence;
        owner.ui.post(()->{
            if(!destroyed && source==wake.generation() && owner.wirelessRendered(epoch) && owner.screenUnlocked())
                LanStandby.start(owner,cancelWake);
        });
        return id->owner.ui.post(()->{
            if(!destroyed && requested && paired() && wake.remember(source,id))refreshResume();
        });
    }
    void clearResume(){
        owner.ui.removeCallbacks(expire);
        owner.ui.removeCallbacks(backgroundCheck);
        owner.ui.removeCallbacks(stopBackground);
        returnUntil=0;
        wake.clear();
        LanStandby.stop(owner);
        Attempt a=current;
        if(a!=null){
            a.hideResume();
            if(a.returnOnly){
                cancel();
                if(resumed && focused && requested && !destroyed)owner.ui.post(reopen);
            }
        }
    }
    void refreshResume(){
        if(!wake.pending())return;
        long now=SystemClock.elapsedRealtime();
        if(destroyed || !requested || !paired() || wake.expired(now)){clearResume();return;}
        if(returnUntil==0 && owner.screenUnlocked()){
            // Prefer Android's natural return. Only a short, fresh unlock
            // may initiate a task switch if the launcher remained on screen.
            returnUntil=now+10_000;
            owner.ui.postDelayed(backgroundCheck,750);
            owner.ui.postDelayed(expire,LanResume.WINDOW);
        }
        Attempt a=current;
        if(a==null)return;
        Link route=a.published;
        if(route==null || !a.active() || !owner.screenUnlocked() ||
           (!a.returnOnly && !owner.canResumeLan(a.resumeId==null?null:a.pending.get()))){
            a.hideResume();return;
        }
        if(!wake.started()){
            owner.ui.removeCallbacks(expire);
            owner.ui.postDelayed(expire,LanResume.WINDOW);
        }
        a.showResume(route,wake.publish(now));
    }

    boolean restoring(){return wake.pending();}
    private final ViewTreeObserver.OnWindowFocusChangeListener focus=value->{
        focused=value;
        if(!value)lostForeground();
        else if(requested && resumed)open();
    };
    private final BroadcastReceiver pairing=new BroadcastReceiver(){
        @Override public void onReceive(Context context,Intent intent){
            if(!registered || !resumed || !owner.foreground ||
               !owner.getPackageName().equals(intent.getPackage()))return;
            // Only the lease query may check a focused picker owned by this
            // Activity. All other messages require the viewer itself to be focused.
            if(!owner.hasWindowFocus()&&!CHECK_GESTURES.equals(intent.getAction()))return;
            if(RETURN_USB.equals(intent.getAction())){
                try{if(startReturn(intent.getStringExtra("route")))setResultCode(38);}
                catch(RuntimeException invalid){abortReturn();}
                return;
            }
            final String id;
            final int family;
            try{
                int port=intent.getIntExtra("port",0);
                if(CHECK_USB.equals(intent.getAction())){
                    if(port<=1024 || port>65535)return;
                    if(intent.hasExtra("route")){
                        String route=intent.getStringExtra("route");
                        if(acceptedRoute==null || !acceptedRoute.equals(route) || acceptedPort!=port ||
                            SystemClock.elapsedRealtime()>=acceptedUntil)return;
                        if(port==owner.port && owner.usbRendered())setResultCode(26);
                        return;
                    }
                    if(owner.awaitingUSB(port)){
                        if(intent.getBooleanExtra("cancel",false))owner.cancelWaitingUSB(port);
                        else setResultCode(30);
                    }else if(owner.usbVideo() && port==owner.port && owner.usbRendered())setResultCode(26);
                    return;
                }
                if(!owner.usbVideo())return;
                if(CHECK_GESTURES.equals(intent.getAction())){
                    if(port!=owner.port||!owner.usbRendered())return;
                    if(owner.canAdjustGestures())setResultCode(36);
                    else if(owner.canKeepPickerLease())setResultCode(37);
                    return;
                }
                if(!ACTION.equals(intent.getAction()))return;
                id=intent.getStringExtra("session");
                family=intent.getIntExtra("device_family",0);
                if(!LanProtocol.validRequest(id,port,owner.port))return;
            }catch(RuntimeException invalid){return;}
            focused=true;
            begin(id,family);
        }
    };

    void resume(){
        if(destroyed || resumed)return;
        resumed=true;
        decor=owner.getWindow().getDecorView();
        focused=owner.hasWindowFocus();
        decor.getViewTreeObserver().addOnWindowFocusChangeListener(focus);
        IntentFilter filter=new IntentFilter(ACTION);
        filter.addAction(CHECK_USB);
        filter.addAction(RETURN_USB);
        filter.addAction(CHECK_GESTURES);
        try{
            if(Build.VERSION.SDK_INT>=33)owner.registerReceiver(pairing,filter,"android.permission.DUMP",
                    owner.ui,Context.RECEIVER_EXPORTED);
            else owner.registerReceiver(pairing,filter,"android.permission.DUMP",owner.ui);
            registered=true;
        }catch(RuntimeException unavailable){registered=false;}
        if(requested && focused)open();
    }
    void pause(){
        owner.ui.removeCallbacks(reopen);
        if(wake.started() || (wake.pending() && owner.screenUnlocked()))clearResume();
        resumed=false;
        focused=false;
        // A singleTask USB touch intent also pauses this Activity. Suspend
        // listening, but retain the user's request until close/forget/destroy.
        lostForeground();
        if(registered){
            registered=false;
            try{owner.unregisterReceiver(pairing);}catch(IllegalArgumentException ignored){}
        }
        if(decor!=null){
            ViewTreeObserver observer=decor.getViewTreeObserver();
            if(observer.isAlive())observer.removeOnWindowFocusChangeListener(focus);
            decor=null;
        }
    }
    void destroy(){
        if(destroyed)return;
        clearResume();
        requested=false;
        pause();
        destroyed=true;
        worker.shutdownNow();
        expiry.shutdown();
    }
    static final class Host {
        final String id,name;
        Host(LanPairHosts.Entry entry){id=entry.id;name=entry.name;}
    }
    List<Host> hosts(){
        ArrayList<Host> list=new ArrayList<>();
        for(LanPairHosts.Entry entry:store.snapshot().entries())list.add(new Host(entry));
        return list;
    }
    boolean paired(){return store.paired();}
    String selectedId(){return store.snapshot().selectedId();}
    static byte[] pairedMac(Context context){return new LanPairStore(context).selected();}
    private boolean editable(){
        return !destroyed && resumed && focused && owner.foreground && owner.hasWindowFocus() &&
            owner.screenUnlocked() && !pairing() && !DisplayActivity.displayBusy();
    }
    private void changed(){
        AirPairProvider.changed(owner);
        owner.lanPairsChanged();
    }
    void select(String id){
        if(!editable())return;
        if(id!=null && !id.equals(selectedId())){
            close();
            if(!store.edit(hosts->hosts.select(id))){
                if(paired())open();
                owner.lanStatus("未能切换电脑，请重试。");return;
            }
            changed();
        }
        open();
    }
    void rename(String id,String label){
        if(!editable())return;
        if(store.edit(hosts->hosts.rename(id,label)))owner.lanPairsChanged();
        else owner.lanStatus("未能更新电脑名称。");
    }
    void forget(){forget(selectedId());}
    void forget(String id){
        if(!editable())return;
        if(selectedId().equals(id))close();
        if(!store.edit(hosts->hosts.forget(id))){
            if(paired())open();
            owner.lanStatus("未能移除配对。");return;
        }
        changed();
        owner.lanStatus(paired()?"已移除配对。":"已移除配对。请选择电脑，或添加新的电脑。");
    }
    boolean pairing(){return adding!=null || prompt!=null;}
    void pairWireless(){
        if(!editable()){
            if(!pairing())owner.lanStatus("请先断开正在使用的副屏，再添加电脑。");
            return;
        }
        close();
        Attempt next=new Attempt(null,false);
        next.enrolling=true;
        current=adding=next;
        owner.lanStatus("正在准备无线配对…");
        worker.execute(next);
    }
    void cancelPair(){
        if(!pairing())return;
        boolean previous=adding!=null;
        cancel();
        owner.lanStatus("已取消，保留原有配对。");
        if(previous && paired() && resumed && focused && owner.foreground)open();
    }
    void open(){
        if(destroyed || pairing() || owner.usbVideo())return;
        if(!paired()){
            owner.lanStatus("点「添加电脑」进行无线配对，或用 USB 连接 Mac。");
            return;
        }
        requested=true;
        if(resumed && current==null && owner.foreground && owner.hasWindowFocus()){
            focused=true;
            begin(null,0);
        }
        refreshResume();
    }
    void close(){clearResume();requested=false;retries=0;owner.ui.removeCallbacks(reopen);cancel();}
    private void clearSheet(){
        adding=null;
        if(prompt!=null){prompt.dismiss();prompt=null;}
    }
    private void lostForeground(){
        boolean enrolling=adding!=null;
        cancel();
        if(enrolling && !destroyed)owner.lanStatus("无线配对已取消，原有配对未改变。");
    }
    private void cancel(){
        acceptedRoute=null;
        abortReturn();
        Attempt old=current;
        current=null;
        clearSheet();
        if(old!=null){
            old.confirmation.complete(false);
            if(!expiry.isShutdown())expiry.execute(old::release);
        }
    }
    private void begin(String id,int family){
        if(id!=null)clearResume();
        cancel();
        Attempt attempt=new Attempt(id,false);
        attempt.family=family;
        current=attempt;
        worker.execute(attempt);
    }
    // This capability is observed only on the already authenticated,
    // rendered TLS socket. No system broadcast alone can enable a transfer.
    void allowWiredReturn(Socket source,int epoch){
        owner.ui.post(()->{
            Attempt live=current;
            if(live==null || !live.active() || live.handed!=source || source==null ||
               source.isClosed() || !owner.wirelessRendered(epoch))return;
            live.allowedReturn=source;
        });
    }
    private boolean startReturn(String route){
        Attempt active=current;
        if(!LanPairReturn.validRoute(route) || returning!=null || active==null ||
           active.allowedReturn==null || pairing())return false;
        WiredReturn proposal=new WiredReturn(active,route);
        if(!proposal.matches() || !owner.offerControl(proposal.proof.wifi(),proposal.epoch))return false;
        returning=proposal;
        owner.ui.postDelayed(proposal.timeout,20_000);
        new Thread(proposal,"MorkSidePad USB check").start();
        return true;
    }
    private void abortReturn(){
        WiredReturn old=returning;
        returning=null;
        if(old==null)return;
        owner.ui.removeCallbacks(old.timeout);
        old.cancelled=true;
        if(!expiry.isShutdown())expiry.execute(()->shut(old.control));
    }
    private final class WiredReturn implements Runnable {
        final Attempt link;
        final Socket stream;
        final int epoch;
        final LanPairReturn proof;
        final LocalSocket control=new LocalSocket();
        volatile boolean cancelled;
        final Runnable timeout=()->{if(returning==this)abortReturn();};
        WiredReturn(Attempt link,String route){
            this.link=link;
            stream=link.allowedReturn;
            // A display mode change may reset the decoder on the same TLS socket.
            // Bind this proposal to the frame epoch active at the time of the request.
            epoch=owner.sequence;
            proof=new LanPairReturn(route,SystemClock.elapsedRealtime());
        }
        boolean matches(){
            return !cancelled && current==link && link.active() && link.handed==stream &&
                link.allowedReturn==stream && !stream.isClosed() &&
                resumed && focused && owner.foreground && owner.hasWindowFocus() && owner.screenUnlocked() &&
                !owner.controlsVisible() && owner.wirelessRendered(epoch) &&
                SystemClock.elapsedRealtime()<proof.until;
        }
        @Override public void run(){
            try{
                if(cancelled)return;
                control.connect(new LocalSocketAddress("morkside_return_"+proof.route,
                    LocalSocketAddress.Namespace.ABSTRACT));
                control.setSoTimeout(20_000);
                if(cancelled)return;
                control.getOutputStream().write(proof.greeting());
                byte[] command=new byte[23];
                new DataInputStream(control.getInputStream()).readFully(command);
                LanPairReturn.Command selected=proof.consume(command,SystemClock.elapsedRealtime());
                if(selected==null || cancelled)return;
                FutureTask<Boolean> approve=new FutureTask<>(()->{
                    if(returning!=this || !matches())return false;
                    // Detach this receipt before the accepted switch closes
                    // its old LAN listener. The control socket remains private.
                    returning=null;
                    owner.ui.removeCallbacks(timeout);
                    boolean committed=owner.acceptWiredReturn(stream,epoch,selected.port,selected.rate);
                    if(committed){
                        acceptedRoute=proof.route;
                        acceptedPort=selected.port;
                        acceptedUntil=SystemClock.elapsedRealtime()+12_000;
                    }
                    return committed;
                });
                if(!owner.ui.post(approve))return;
                boolean accepted;
                try{accepted=approve.get(1800,TimeUnit.MILLISECONDS);}
                finally{approve.cancel(false);}
                control.getOutputStream().write(accepted?1:0);
            }catch(Exception rejected){
                // No intent or alternative transport is ever launched on failure.
            }finally{
                shut(control);
                owner.ui.post(()->{
                    if(returning==this)returning=null;
                    owner.ui.removeCallbacks(timeout);
                });
            }
        }
    }

    private static void shut(Closeable c){
        if(c!=null)try{c.close();}catch(IOException|RuntimeException ignored){}
    }
    private static final class Link {
        final Network network;
        final LinkAddress address;
        Link(Network n,LinkAddress ip){network=n;address=ip;}
        boolean same(Link other){
            return other!=null && network.equals(other.network) && address.equals(other.address);
        }
    }
    // Only the frequency of the active Wi-Fi link. Never request SSID,
    // BSSID, location access or any new permission for band detection.
    int frequency(){
        try{
            ConnectivityManager cm=owner.getSystemService(ConnectivityManager.class);
            Network n=cm==null?null:cm.getActiveNetwork();
            if(n==null)return 0;
            NetworkCapabilities caps=cm.getNetworkCapabilities(n);
            if(caps==null||!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)||
               caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN))return 0;
            Object info=caps.getTransportInfo();
            if(info instanceof android.net.wifi.WifiInfo)return ((android.net.wifi.WifiInfo)info).getFrequency();
        }catch(RuntimeException ignored){}
        return 0;
    }
    private Link wifi(){
        ConnectivityManager cm=owner.getSystemService(ConnectivityManager.class);
        if(cm==null)return null;
        Network n=cm.getActiveNetwork();
        if(n==null)return null;
        NetworkCapabilities caps=cm.getNetworkCapabilities(n);
        LinkProperties props=cm.getLinkProperties(n);
        if(caps==null || props==null || !caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
           caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ||
           !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN))return null;
        for(LinkAddress a:props.getLinkAddresses())
            if(LanProtocol.host(a.getAddress(),a.getPrefixLength()))return new Link(n,a);
        return null;
    }

    private final class Advert implements NsdManager.RegistrationListener {
        final NsdManager nsd=owner.getSystemService(NsdManager.class);
        private boolean closed;
        synchronized void publish(Link link,int port,String name){
            // API 31/32 have no network-scoped NSD. Only publish on their
            // active Wi-Fi route. The listener itself remains bound to that
            // exact private IPv4 address and rejects off-subnet connections.
            if(closed || nsd==null || !link.same(wifi()))return;
            try{
                NsdServiceInfo info=new NsdServiceInfo();
                info.setServiceType("_padside._tcp");
                info.setServiceName(name);
                info.setPort(port);
                if(Build.VERSION.SDK_INT>=33)info.setNetwork(link.network);
                else{
                    // Legacy NSD cannot scope an advertisement to an interface.
                    // On a multihomed tablet use the on-screen address instead.
                    ConnectivityManager cm=owner.getSystemService(ConnectivityManager.class);
                    if(cm==null)return;
                    for(Network network:cm.getAllNetworks()){
                        if(network.equals(link.network))continue;
                        NetworkCapabilities other=cm.getNetworkCapabilities(network);
                        if(other!=null && !other.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR))return;
                    }
                }
                nsd.registerService(info,NsdManager.PROTOCOL_DNS_SD,this);
            }catch(RuntimeException|NoSuchMethodError unsupported){closed=true;}
        }
        synchronized void withdraw(){
            closed=true;
            if(nsd!=null)try{nsd.unregisterService(this);}catch(RuntimeException ignored){}
        }
        @Override public synchronized void onServiceRegistered(NsdServiceInfo info){
            if(closed)withdraw();
        }
        @Override public void onRegistrationFailed(NsdServiceInfo info,int error){}
        @Override public void onServiceUnregistered(NsdServiceInfo info){}
        @Override public void onUnregistrationFailed(NsdServiceInfo info,int error){}
    }

    private final class Attempt implements Runnable {
        private final int epoch=owner.sequence;
        private String session;
        private boolean enrolling;
        private int family;
        private final CompletableFuture<Boolean> confirmation=new CompletableFuture<>();
        private long invitationDeadline;
        private final AtomicReference<LocalSocket> pairingSocket=new AtomicReference<>();
        private final AtomicReference<SSLServerSocket> server=new AtomicReference<>();
        private final AtomicReference<SSLSocket> pending=new AtomicReference<>();
        private final AtomicReference<Advert> advert=new AtomicReference<>();
        private final AtomicReference<Advert> resumeAdvert=new AtomicReference<>();
        private volatile Link published;
        private byte[] resumeId; // UI only, belongs to the reserved socket
        private volatile Socket handed;
        private Socket allowedReturn;
        private String failure="无线连接未就绪，请确认两台设备连接了同一 Wi-Fi。";
        private final boolean returnOnly;
        Attempt(String id,boolean returnOnly){session=id;this.returnOnly=returnOnly;}

        private boolean active(){return current==this && (returnOnly || (resumed && focused && owner.foreground));}
        private void check()throws IOException{
            if(!active() || (session!=null && (!owner.usbVideo() || owner.sequence!=epoch)) ||
               (enrolling && (owner.sequence!=epoch || !owner.screenUnlocked() ||
                    (invitationDeadline!=0 && SystemClock.elapsedRealtime()>=invitationDeadline))))throw new IOException();
        }
        private void status(String message){
            owner.ui.post(()->{if(active() && owner.hasWindowFocus())owner.lanStatus(message);});
        }
        void showResume(Link route,String name){
            SSLServerSocket listener=server.get();
            if(listener==null || resumeAdvert.get()!=null)return;
            Advert record=new Advert();
            resumeAdvert.set(record);
            if(published==route)record.publish(route,listener.getLocalPort(),name);
            else hideResume();
        }
        void hideResume(){
            Advert record=resumeAdvert.getAndSet(null);
            if(record!=null)record.withdraw();
        }
        void release(){
            published=null;
            hideResume();
            shut(server.getAndSet(null));
            shut(pairingSocket.getAndSet(null));
            shut(pending.getAndSet(null));
            Advert record=advert.getAndSet(null);
            if(record!=null)record.withdraw();
        }
        private void showSheet(Consumer<LanPairPrompt> update){
            owner.ui.post(()->{
                if(!active() || !owner.hasWindowFocus() || !owner.screenUnlocked())return;
                if(prompt==null)prompt=new LanPairPrompt(owner,LanEndpoint.this::cancelPair);
                update.accept(prompt);
            });
        }
        private void confirmUSB(LocalSocket usb)throws IOException{
            StructPollfd state=new StructPollfd();
            state.fd=usb.getFileDescriptor();
            if(state.fd==null || !state.fd.valid())throw new IOException();
            state.events=(short)OsConstants.POLLIN;
            StructPollfd[] descriptors={state};
            LanPairProtocol.awaitDecision(confirmation,55_000,ms->{
                check();
                try{
                    if(!state.fd.valid() || Os.poll(descriptors,ms)!=0)throw new IOException();
                }catch(ErrnoException closed){throw new IOException(closed);}
            });
            check();
        }
        private byte[] readKey()throws Exception{
            byte[] old=pairedMac(owner);
            if(session==null){
                if(old==null)throw new IOException();
                return old;
            }
            LocalSocket usb=new LocalSocket();
            pairingSocket.set(usb);
            check();
            usb.connect(new LocalSocketAddress("padside_lan_"+session,LocalSocketAddress.Namespace.ABSTRACT));
            usb.setSoTimeout(2400);
            usb.getOutputStream().write(LanProtocol.introduction(session));
            byte[] key=new byte[65];
            new DataInputStream(usb.getInputStream()).readFully(key);
            LanProtocol.publicKey(key);
            check();
            // Connecting a different computer by cable must not silently
            // replace the computer that is allowed to send wireless video.
            if((old!=null && !MessageDigest.isEqual(old,key)) ||
               (old==null && !store.snapshot().entries().isEmpty())){
                failure="未确认切换电脑，已保留原有配对。";
                String id=LanPairHosts.identifier(key);
                showSheet(sheet->sheet.switchUSB(id,()->confirmation.complete(true)));
                confirmUSB(usb);
            }
            return key;
        }
        private void remember(byte[] key,int port,byte[] reply)throws IOException{
            LocalSocket usb=pairingSocket.get();
            boolean switched=store.remember(key,port,reply!=null,family,this::check,()->{
                if(reply!=null){
                    if(usb==null || pairingSocket.get()!=usb)throw new IOException();
                    usb.getOutputStream().write(reply);
                }
            });
            if(switched)AirPairProvider.changed(owner);
        }
        private void pairedUI(){
            owner.ui.post(()->{
                if(!active())return;
                clearSheet();
                requested=true;
                owner.lanPairsChanged();
                owner.lanStatus("已配对，等待 Mac 无线连接。");
            });
        }
        private byte[] enroll(SSLServerSocket listener,Link link,LanIdentity identity)throws Exception{
            failure="无线配对未完成，原有配对已保留。请在两端重新开始。";
            invitationDeadline=SystemClock.elapsedRealtime()+120_000;
            String name=LanPairProtocol.invitation();
            int port=listener.getLocalPort();
            Advert offer=new Advert();
            advert.set(offer);
            check();
            offer.publish(link,port,name);
            String address=link.address.getAddress().getHostAddress()+":"+port;
            showSheet(sheet->sheet.discover(name,address));
            ScheduledFuture<?> deadline=expiry.schedule(()->{
                confirmation.complete(false);
                release();
            },120,TimeUnit.SECONDS);
            try{
                while(active() && link.same(wifi())){
                    check();
                    SSLSocket socket;
                    try{socket=(SSLSocket)listener.accept();}
                    catch(SocketTimeoutException idle){continue;}
                    pending.set(socket);
                    try{
                        check();
                        if(!link.address.getAddress().equals(socket.getLocalAddress()) ||
                            !LanProtocol.peer(link.address.getAddress(),link.address.getPrefixLength(),socket.getInetAddress()))
                            continue;
                        socket.setSoTimeout(6_000);
                        socket.setTcpNoDelay(true);
                        socket.setUseClientMode(false);
                        socket.setEnabledProtocols(new String[]{"TLSv1.3"});
                        socket.startHandshake();
                        if(!"TLSv1.3".equals(socket.getSession().getProtocol()))throw new IOException();
                        check();
                        socket.setSoTimeout((int)Math.max(1,invitationDeadline-SystemClock.elapsedRealtime()));
                        LanPairProtocol.Accepted approved=LanPairProtocol.pair(new DataInputStream(socket.getInputStream()),socket.getOutputStream(),
                            identity.fingerprint,new LanPairProtocol.Consent(){
                                @Override public void display(String id,String comparison)throws IOException{
                                    check();
                                    if(!link.same(wifi()))throw new IOException();
                                    offer.withdraw();
                                    showSheet(sheet->sheet.compare(id,comparison,()->confirmation.complete(true)));
                                }
                                @Override public void awaitConfirmation()throws IOException{
                                    LanPairProtocol.awaitDecision(confirmation,
                                        invitationDeadline-SystemClock.elapsedRealtime(),socket);
                                    check();
                                }
                            });
                        check();
                        if(!link.same(wifi()) || pending.get()!=socket)throw new IOException();
                        byte[] key=approved.point;
                        byte[] reply=LanPairProtocol.receipt(identity.fingerprint,link.address.getAddress(),port,
                            DisplayCaps.product());
                        boolean switched=store.remember(key,port,true,approved.family,this::check,()->{
                            if(!link.same(wifi()) || pending.get()!=socket)throw new IOException();
                            socket.getOutputStream().write(reply);
                            socket.getOutputStream().flush();
                        });
                        if(switched)AirPairProvider.changed(owner);
                        return key;
                    }finally{
                        if(pending.compareAndSet(socket,null))shut(socket);
                    }
                }
                throw new IOException();
            }finally{
                deadline.cancel(false);
                if(advert.compareAndSet(offer,null))offer.withdraw();
            }
        }
        private SSLServerSocket bind(LanIdentity identity,Link link)throws Exception{
            int wanted=store.port();
            if(wanted<=1024 || wanted>65535)wanted=LanProtocol.DEFAULT_PORT;
            // A stale reconnect to the previously saved port must not consume
            // this single-use invitation. Use a fresh OS-assigned port here.
            int[] choices=enrolling?new int[]{0}:new int[]{wanted,0};
            for(int port:choices){
                SSLServerSocket socket=identity.listener();
                server.set(socket);
                check();
                try{
                    socket.setReuseAddress(true);
                    socket.setSoTimeout(650);
                    socket.bind(new InetSocketAddress(link.address.getAddress(),port),3);
                    return socket;
                }catch(BindException busy){shut(server.getAndSet(null));}
            }
            throw new IOException();
        }
        private boolean canResume(SSLSocket socket,byte[] id){
            return resumeAdvert.get()!=null && wake.matches(id,SystemClock.elapsedRealtime()) &&
                paired() && owner.canResumeLan(socket);
        }
        // This runs after the paired TLS challenge and exact RESUME command.
        // Until the real Activity has focus and a Surface, withhold the ACK.
        private void awaitViewer(SSLSocket socket,byte[] id,FutureTask<Boolean> slot){
            if(slot.isDone())return;
            long now=SystemClock.elapsedRealtime();
            if(!active() || pending.get()!=socket || resumeAdvert.get()==null || !paired() ||
               !wake.matches(id,now) || !owner.screenUnlocked()){
                slot.cancel(false);return;
            }
            if(owner.canResumeLan(socket)){slot.run();return;}
            if(!owner.foreground && !broughtBack){
                if(now>=returnUntil || !owner.bringBackLan()){slot.cancel(false);return;}
                broughtBack=true;
            }
            owner.ui.postDelayed(()->awaitViewer(socket,id,slot),50);
        }
        private boolean broughtBack;
        private boolean reserve(SSLSocket socket,Link link,byte[] id)throws IOException{
            if(returnOnly && id==null)return false;
            if((handed!=null && !handed.isClosed()) || !link.same(wifi()))return false;
            FutureTask<Boolean> slot=new FutureTask<>(()->{
                if(!active() || pending.get()!=socket || (id!=null && !canResume(socket,id)) ||
                   !owner.reserveLan(socket))return false;
                resumeId=id;
                return true;
            });
            if(!owner.ui.post(returnOnly ? ()->awaitViewer(socket,id,slot):slot))return false;
            try{
                return slot.get(returnOnly ? 2600:900,TimeUnit.MILLISECONDS) && active() &&
                    pending.get()==socket && link.same(wifi());
            }catch(InterruptedException stop){
                Thread.currentThread().interrupt();
                throw new IOException();
            }catch(ExecutionException|TimeoutException|java.util.concurrent.CancellationException invalid){return false;}
            finally{slot.cancel(false);}
        }
        private final class Deadline implements LanProtocol.ApprovalWindow {
            final SSLSocket socket;
            ScheduledFuture<?> timer;
            Deadline(SSLSocket socket){this.socket=socket;}
            void cancel(){if(timer!=null)timer.cancel(false);}
            @Override public void setWaiting(boolean waiting)throws IOException{
                cancel();
                check();
                if(pending.get()!=socket)throw new IOException();
                socket.setSoTimeout(waiting ? 305000 : 2200);
                timer=expiry.schedule(()->{
                    if(pending.compareAndSet(socket,null))shut(socket);
                },waiting ? 310:4,TimeUnit.SECONDS);
            }
        }
        private void serve(SSLServerSocket listener,Link link,PublicKey trusted,byte[] hint)throws Exception{
            while(active() && link.same(wifi())){
                final SSLSocket socket;
                try{socket=(SSLSocket)listener.accept();}
                catch(SocketTimeoutException timeout){continue;}
                pending.set(socket);
                Deadline deadline=new Deadline(socket);
                try{
                    check();
                    if(!link.address.getAddress().equals(socket.getLocalAddress()) ||
                       !LanProtocol.peer(link.address.getAddress(),link.address.getPrefixLength(),socket.getInetAddress()) ||
                       !link.same(wifi()))continue;
                    deadline.setWaiting(false);
                    socket.setTcpNoDelay(true);
                    socket.setUseClientMode(false);
                    socket.setEnabledProtocols(new String[]{"TLSv1.3"});
                    socket.startHandshake();
                    if(!"TLSv1.3".equals(socket.getSession().getProtocol()))continue;
                    check();
                    int command=LanProtocol.authorize(trusted,socket.getInputStream(),socket.getOutputStream(),
                        ()->reserve(socket,link,null),hint,deadline,id->reserve(socket,link,id));
                    if(command==LanProtocol.PING || !link.same(wifi()))continue;
                    check();
                    socket.setSoTimeout(4200);
                    boolean restoring=command==LanProtocol.RESUME || command==LanProtocol.RESUME_FAST;
                    owner.ui.post(()->{
                        if(!active() || !pending.compareAndSet(socket,null))return;
                        if(!owner.hasWindowFocus() || (restoring && !canResume(socket,resumeId))){
                            expiry.execute(()->shut(socket));return;
                        }
                        handed=socket;retries=0;
                        owner.lanAccepted(socket,command==LanProtocol.VIDEO_FAST || command==LanProtocol.RESUME_FAST);
                    });
                    while(active() && pending.get()==socket)Thread.sleep(8);
                }catch(IOException|java.security.GeneralSecurityException|RuntimeException rejected){
                    // A failed or timed-out peer cannot close the listener or replace the pairing.
                }finally{
                    deadline.cancel();
                    if(pending.compareAndSet(socket,null))shut(socket);
                    // Runs after a delayed reserve callback on the same UI queue.
                    owner.ui.post(()->{
                        resumeId=null;
                        owner.releaseLan(socket);
                        if(active() && handed!=socket)refreshResume();
                    });
                }
            }
        }
        @Override public void run(){
            ScheduledFuture<?> timeout=null;
            try{
                check();
                if(session!=null)timeout=expiry.schedule(()->shut(pairingSocket.getAndSet(null)),60,TimeUnit.SECONDS);
                byte[] key=enrolling?null:readKey();
                LanIdentity identity=LanIdentity.load();
                boolean waiting=false;
                while(active()){
                    check();
                    Link link=wifi();
                    if(link==null){
                        if(session!=null || enrolling)throw new IOException();
                        if(!waiting)status("请连接与 Mac 相同的 Wi-Fi，暂不支持 VPN 或公网。");
                        waiting=true;
                        Thread.sleep(1300);
                        continue;
                    }
                    waiting=false;
                    SSLServerSocket listener=bind(identity,link);
                    int port=listener.getLocalPort();
                    if(!link.same(wifi()))throw new IOException();
                    if(enrolling){
                        key=enroll(listener,link,identity);
                        enrolling=false;
                        pairedUI();
                    }else{
                        if(!returnOnly)remember(key,port,session==null ? null:
                            LanProtocol.reply(identity.fingerprint,link.address.getAddress(),port));
                        if(session!=null){
                            shut(pairingSocket.getAndSet(null));
                            timeout.cancel(false);
                            session=null;
                            pairedUI();
                        }else if(!returnOnly)status("等待已配对的 Mac 连接。");
                    }
                    PublicKey trusted=LanProtocol.publicKey(key);
                    byte[] hint=MessageDigest.getInstance("SHA-256").digest(key);
                    check();
                    if(!returnOnly){
                        Advert record=new Advert();
                        advert.set(record);
                        check();
                        record.publish(link,port,LanProtocol.service(identity.fingerprint));
                    }
                    published=link;
                    owner.ui.post(()->{if(active())refreshResume();});
                    serve(listener,link,trusted,hint);
                    release();
                }
            }catch(Exception error){
                owner.ui.post(()->{
                    if(current==this){
                        current=null;
                        clearSheet();
                        if(resumed && owner.hasWindowFocus()){
                            owner.lanStatus(failure);
                            if(enrolling && paired())requested=true;
                            // A Wi-Fi route or address may change between bind
                            // and publish. Rebuild only the foreground listener.
                            if(session==null && requested && paired() && retries<16){
                                owner.ui.removeCallbacks(reopen);
                                owner.ui.postDelayed(reopen,Math.min(4000,500+450*retries++));
                            }
                        }
                    }
                });
            }finally{
                if(timeout!=null)timeout.cancel(false);
                release();
            }
        }
    }
}
