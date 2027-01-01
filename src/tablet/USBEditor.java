package local.padside.touch;

import android.content.*;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.os.Build;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicReference;

/** Separate, ephemeral ADB channel. The Mac checks the signed package and
 * receiver foreground state. Never accept input from an arbitrary LAN socket. */
final class USBEditor {
    private final DisplayActivity owner;
    private final PadEditor editor;
    private final AtomicReference<Pipe> active=new AtomicReference<>();
    private boolean registered;
    private static final String ACTION="local.padside.touch.OPEN_EDITOR";
    USBEditor(DisplayActivity owner,PadEditor editor){this.owner=owner;this.editor=editor;}
    private final BroadcastReceiver open=new BroadcastReceiver(){
        @Override public void onReceive(Context context,Intent intent){
            if(!registered || !owner.touchReady() || !owner.usbRendered() ||
               !ACTION.equals(intent.getAction()) || !owner.getPackageName().equals(intent.getPackage()))return;
            String session;
            try{
                if(intent.getIntExtra("port",0)!=owner.port)return;
                session=intent.getStringExtra("session");
            }catch(RuntimeException invalid){return;}
            if(session==null||!session.matches("[0-9a-f]{32}"))return;
            stop();
            Pipe next=new Pipe(owner.sequence,session);
            active.set(next);
            next.start();
        }
    };
    void resume(){
        if(registered)return;
        try{
            IntentFilter f=new IntentFilter(ACTION);
            if(Build.VERSION.SDK_INT>=33)owner.registerReceiver(open,f,"android.permission.DUMP",owner.ui,Context.RECEIVER_EXPORTED);
            else owner.registerReceiver(open,f,"android.permission.DUMP",owner.ui);
            registered=true;
        }catch(RuntimeException ignored){}
    }
    void pause(){
        if(registered){
            registered=false;
            try{owner.unregisterReceiver(open);}catch(IllegalArgumentException ignored){}
        }
        stop();
    }
    void stop(){Pipe p=active.getAndSet(null);if(p!=null)p.shutdown();}
    boolean ready(){Pipe p=active.get();return p!=null&&p.ready&&p.current();}
    int keyboardAt(int y){
        Pipe p=active.get();
        return p!=null && p.ready && p.current() ?
            p.region.at(y,android.os.SystemClock.uptimeMillis()):0;
    }
    boolean send(byte[] data){
        Pipe p=active.get();
        if(p==null||!p.ready||!p.current())return false;
        if(p.out.offer(data))return true;
        p.shutdown();return false;
    }
    private final class Pipe {
        final int epoch;
        final String session;
        final LocalSocket socket=new LocalSocket();
        final KeyboardRegion region=new KeyboardRegion();
        final ArrayBlockingQueue<byte[]> out=new ArrayBlockingQueue<>(12);
        volatile boolean ready,closed;
        Pipe(int epoch,String session){this.epoch=epoch;this.session=session;}
        boolean current(){return active.get()==this && !closed && owner.sequence==epoch && owner.foreground && owner.usbRendered();}
        void start(){new Thread(this::read,"padside USB editor").start();}
        void shutdown(){
            closed=true;ready=false;out.clear();
            try{socket.shutdownInput();}catch(Exception ignored){}
            try{socket.shutdownOutput();}catch(Exception ignored){}
            try{socket.close();}catch(IOException ignored){}
        }
        void read(){
            try{
                if(!current())return;
                socket.connect(new LocalSocketAddress("padside_editor_"+session,LocalSocketAddress.Namespace.ABSTRACT));
                int uid=socket.getPeerCredentials().getUid();
                if(uid!=2000&&uid!=0)return;
                socket.setSoTimeout(2900);
                DataInputStream input=new DataInputStream(socket.getInputStream());
                OutputStream output=socket.getOutputStream();
                output.write(("PI01"+session).getBytes(StandardCharsets.US_ASCII));
                if(input.readUnsignedByte()!=0x85||input.readInt()!=8)return;
                byte[] cap=new byte[8];input.readFully(cap);
                if(!Arrays.equals(cap,PadEditor.CAPABILITY)||!current())return;
                socket.setSoTimeout(0);
                ready=true;
                new Thread(()->write(output),"padside text send").start();
                while(current()){
                    int type=input.readUnsignedByte(),len=input.readInt();
                    if(type==0x88&&len==8){
                        int id=input.readInt(),lo=input.readUnsignedShort(),hi=input.readUnsignedShort();
                        long received=android.os.SystemClock.uptimeMillis();
                        owner.ui.post(()->{if(current())region.set(id,lo,hi,received);});
                        continue;
                    }
                    if(type!=0x87||len!=5)return;
                    int ticket=input.readInt(),code=input.readUnsignedByte();
                    owner.ui.post(()->{if(current())editor.reply(epoch,ticket,code);});
                }
            }catch(IOException|RuntimeException ignored){}
            finally{
                shutdown();
                if(active.compareAndSet(this,null))owner.ui.post(()->{
                    if(active.get()==null&&epoch==owner.sequence)editor.close(false);
                });
            }
        }
        void write(OutputStream stream){
            try{
                while(current()){
                    byte[] data=out.poll(500,TimeUnit.MILLISECONDS);
                    if(data!=null&&current()){stream.write(data);stream.flush();}
                }
            }catch(IOException|InterruptedException|RuntimeException ignored){}
            finally{shutdown();}
        }
    }
}
