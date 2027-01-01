package local.padside.touch;

import android.content.Context;
import android.content.Intent;
import android.net.ConnectivityManager;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import java.io.Closeable;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.SocketTimeoutException;
import java.nio.ByteBuffer;
import java.security.GeneralSecurityException;
import java.security.PublicKey;
import java.security.SecureRandom;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;

// An association uses a single-use rendezvous only on the active AirPlay route.
// The datagram is a wake-up hint. Authorization requires the paired Mac's
// signature inside the pinned TLS session, before any Bluetooth operation.
final class AirTouchLink {
    interface Events {
        void armed(byte[] host);
        void linked();
        void failed(String message);
    }
    private static final String PUBLIC_POINT="local.padside.touch.AIR_MAC_PUBLIC";
    private static final String RETRY="请将平板设为扩展屏。可在 Mac 打开 MorkSidePad，或在「连接」页开启「AirPlay 后台唤醒」后重新投屏。";
    private static final String PAIR="请先在 MorkSidePad 首页点「添加电脑」完成配对，然后重新投屏。";
    private static final String CHANGED="投屏连接已改变，请重新开启触控。";
    private static final int PORT=47847;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private final AirActivity page;
    private final AirContinuity.Route route;
    private final Events events;
    private boolean started;
    private volatile boolean closed;
    private volatile SSLServerSocket server;
    private volatile SSLSocket client;
    private final Runnable deadline=()->finish("开启触控超时，请检查 Mac 上的 MorkSidePad 和蓝牙连接。");

    // Read once in the main process. The private :airplay process can outlive
    // a previous pairing and would otherwise see cached SharedPreferences.
    static Intent receiver(Context owner){
        try{return receiver(owner,LanEndpoint.pairedMac(owner));}
        catch(RuntimeException invalid){return receiver(owner,null);}
    }
    static Intent receiver(Context owner,byte[] raw){
        Intent launch=new Intent(owner,AirActivity.class);
        if(raw!=null&&raw.length==65&&raw[0]==4)launch.putExtra(PUBLIC_POINT,raw.clone());
        return launch;
    }
    static boolean paired(Intent launch){return launch.hasExtra(PUBLIC_POINT);}
    static boolean samePair(Intent launch,byte[] current){
        return current!=null&&java.util.Arrays.equals(current,launch.getByteArrayExtra(PUBLIC_POINT));
    }
    AirTouchLink(AirActivity page,AirContinuity.Route route,Events events){
        this.page=page;this.route=route;this.events=events;
    }
    private boolean current(){
        return page.videoActive()&&!page.isFinishing()&&route!=null&&route.same(page.route());
    }
    void start(){
        if(closed||started)return;
        started=true;
        if(!current()){finish(CHANGED);return;}
        byte[] raw=page.getIntent().getByteArrayExtra(PUBLIC_POINT);
        if(raw==null){finish(PAIR);return;}
        ui.postDelayed(deadline,45000);
        new Thread(()->run(raw),"PadSide-AirTouch").start();
    }
    private void finish(String error){
        if(closed)return;
        if(!current())error=CHANGED;
        close();
        Log.i("PadSideAir",error==null?"touch association confirmed":"touch association stopped: "+error);
        if(error==null)events.linked();else events.failed(error);
    }
    private static void shut(Closeable c){
        if(c!=null)try{c.close();}catch(IOException|RuntimeException ignored){}
    }
    void close(){
        if(closed)return;
        closed=true;
        ui.removeCallbacksAndMessages(null);
        SSLSocket connection=client;
        SSLServerSocket listener=server;
        if(connection!=null||listener!=null)
            new Thread(()->{shut(listener);shut(connection);},"PadSide-AirClose").start();
    }

    // Android may omit an IPv6 zone in socket metadata. Supply only the
    // current Wi-Fi interface index, never replace a conflicting zone.
    static InetAddress scoped(InetAddress address,int index)throws IOException{
        if(!(address instanceof Inet6Address)||!address.isLinkLocalAddress())return address;
        int old=((Inet6Address)address).getScopeId();
        if(index<=0||(old!=0&&old!=index))throw new IOException();
        return Inet6Address.getByAddress(null,address.getAddress(),index);
    }
    private Network wifi()throws IOException{
        if(closed)throw new IOException();
        ConnectivityManager cm=page.getSystemService(ConnectivityManager.class);
        Network net=cm.getActiveNetwork();
        if(net==null||net.getNetworkHandle()!=route.network)throw new IOException();
        NetworkCapabilities caps=cm.getNetworkCapabilities(net);
        if(caps==null||!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)||
           caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN))throw new IOException();
        return net;
    }
    private int index(Network net)throws IOException{
        LinkProperties props=page.getSystemService(ConnectivityManager.class).getLinkProperties(net);
        if(props==null||props.getInterfaceName()==null)throw new IOException();
        NetworkInterface nic=NetworkInterface.getByName(props.getInterfaceName());
        if(nic==null||nic.getIndex()<=0)throw new IOException();
        for(android.net.LinkAddress item:props.getLinkAddresses())
            if(item.getAddress().equals(route.local))return nic.getIndex();
        throw new IOException();
    }
    static byte[] hint(int port)throws IOException{
        if(port<=1024||port>65535)throw new IOException();
        return ByteBuffer.allocate(6).putInt(0x50534131).putShort((short)port).array();
    }
    private SSLSocket accept(LanIdentity identity)throws Exception{
        Network net=wifi();
        int index=index(net);
        InetAddress local=scoped(route.local,index),remote=scoped(route.remote,index);
        try(SSLServerSocket listener=identity.listener();DatagramSocket wake=new DatagramSocket(null)){
            server=listener;
            wifi();
            listener.bind(new InetSocketAddress(local,0),2);
            net.bindSocket(wake);
            wake.bind(new InetSocketAddress(local,0));
            byte[] data=hint(listener.getLocalPort());
            DatagramPacket offer=new DatagramPacket(data,data.length,remote,PORT);
            Log.i("PadSideAir","touch association waiting for sender");
            // Allow for display negotiation and a cold launch of the paired Mac app.
            long end=SystemClock.elapsedRealtime()+12000,next=0;
            while(!closed){
                long now=SystemClock.elapsedRealtime();
                if(now>=end)break;
                if(now>=next){
                    wifi();
                    wake.send(offer);
                    next=now+400;
                }
                listener.setSoTimeout((int)(Math.min(end,next)-now));
                SSLSocket socket;
                try{socket=(SSLSocket)listener.accept();}
                catch(SocketTimeoutException retry){continue;}
                boolean keep=false;
                try{
                    if(!closed&&local.equals(scoped(socket.getLocalAddress(),index))&&
                       remote.equals(scoped(socket.getInetAddress(),index))){
                        client=socket;
                        keep=true;
                        return socket;
                    }
                }finally{if(!keep)shut(socket);}
            }
            throw new SocketTimeoutException();
        }finally{server=null;}
    }
    static void authorize(PublicKey key,DataInputStream in,OutputStream out)
            throws GeneralSecurityException,IOException{
        byte[] challenge=new byte[36];
        new SecureRandom().nextBytes(challenge);
        ByteBuffer.wrap(challenge).putInt(0x50534131); // PSA1, distinct from PSW1
        out.write(challenge);out.flush();
        int n=in.readUnsignedShort();
        if(n<8||n>72)throw new IOException();
        byte[] signature=new byte[n];
        in.readFully(signature);
        LanProtocol.verify(key,challenge,signature);
        out.write(new byte[]{'O','K','A','1'});out.flush();
    }
    static byte[] readHost(DataInputStream in)throws IOException{
        if(in.readInt()!=0x41524d41)throw new IOException(); // ARMA
        byte[] host=new byte[32];in.readFully(host);
        for(byte b:host)if(b!=0)return host;
        throw new IOException();
    }
    static void readLinked(DataInputStream in)throws IOException{
        if(in.readInt()!=0x4c494e4b)throw new IOException(); // LINK
    }
    private void run(byte[] raw){
        String error=PAIR;
        try{
            PublicKey key=LanProtocol.publicKey(raw);
            LanIdentity identity=LanIdentity.existing();
            error=RETRY;
            try(SSLSocket socket=accept(identity)){
                wifi();
                socket.setTcpNoDelay(true);
                socket.setSoTimeout(5000);
                socket.setUseClientMode(false);
                socket.setEnabledProtocols(new String[]{"TLSv1.3"});
                socket.startHandshake();
                if(!"TLSv1.3".equals(socket.getSession().getProtocol()))throw new IOException();
                wifi();
                error="未能验证这台 Mac，请检查 MorkSidePad 无线配对和 Mac 上的授权提示。";
                socket.setSoTimeout(16000);
                DataInputStream in=new DataInputStream(socket.getInputStream());
                authorize(key,in,socket.getOutputStream());
                Log.i("PadSideAir","touch association sender verified");
                error="Mac 还没准备好，请确认平板是横向扩展屏，且两端蓝牙已开启。";
                socket.setSoTimeout(10000);
                byte[] host=readHost(in);
                wifi();
                ui.post(()->{
                    if(closed)return;
                    if(!current()){finish(CHANGED);return;}
                    events.armed(host);
                });
                error="Mac 未能关联这块扩展屏，请检查蓝牙配对后重试。";
                socket.setSoTimeout(20000);
                readLinked(in);
                wifi();
                error=null;
            }finally{client=null;}
        }catch(Exception e){/* No identifiers or credentials in errors. */}
        String result=error;
        if(!closed)ui.post(()->finish(result));
    }
}
