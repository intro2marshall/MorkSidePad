package local.padside.touch;

import java.io.DataOutputStream;
import java.io.IOException;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;
import javax.net.ssl.SSLSocket;

// One authenticated video connection. Delayed work never looks up a new writer.
final class LanScreenLock {
    interface Timer { void after(Runnable job,long millis); }
    static boolean advertised(boolean wireless,Socket link,int kind,ByteBuffer body){
        return wireless && link instanceof SSLSocket && kind==0x85 && body.remaining()==8 &&
            body.getLong(body.position())==0x50534c4f434b3031L; // PSLOCK01
    }
    static boolean wakeAdvertised(boolean wireless,Socket link,int kind,ByteBuffer body){
        return wireless && link instanceof SSLSocket && kind==0x85 && body.remaining()==8 &&
            body.getLong(body.position())==0x505357414b453031L; // PSWAKE01
    }

    final Socket link;
    private final DataOutputStream writer;
    private final Object outputLock;
    private final Timer timer;
    private final Runnable close;
    private final Consumer<byte[]> sent;
    private volatile boolean ending,flushed;
    private boolean decided,disabled;

    LanScreenLock(Socket link,DataOutputStream writer,Object outputLock,Timer timer,Runnable close){
        this(link,writer,outputLock,timer,close,null);
    }
    LanScreenLock(Socket link,DataOutputStream writer,Object outputLock,Timer timer,Runnable close,
                  Consumer<byte[]> sent){
        this.link=link;this.writer=writer;this.outputLock=outputLock;this.timer=timer;this.close=close;
        this.sent=sent;
    }

    void disableResume(){disabled=true;}
    boolean ending(){return ending;}

    // Explicit disconnect uses the same negotiated terminal notice as a lock
    // without wake support. No random wake ID or resume callback is produced.
    void stopWithoutResume(){
        if(decided||link.isClosed())return;
        disabled=true;ending=true;
        decide(true);
    }

    // UI thread. Pause or surface loss can precede SCREEN_OFF and the keyguard.
    void pause(boolean locked,BooleanSupplier recheck){
        if(decided || link.isClosed())return;
        if(locked){ending=true;decide(true);}
        else if(!ending){
            ending=true;
            timer.after(()->{if(!decided)decide(recheck.getAsBoolean());},250);
        }
    }

    void resumed(){if(ending)decide(false);}

    private void decide(boolean locked){
        if(decided)return;
        decided=true;
        if(!locked){close.run();return;}
        // Keep the reader alive for the Mac's FIN. Bound even a blocked write.
        timer.after(()->{if(!link.isClosed())close.run();},400);
        Consumer<byte[]> notify=disabled?null:sent;
        new Thread(()->{
            try{
                byte[] id=null;
                if(notify!=null){
                    id=new byte[16];
                    SecureRandom random=new SecureRandom();
                    do{random.nextBytes(id);}while(Arrays.equals(id,new byte[16]));
                }
                synchronized(outputLock){
                    if(link.isClosed())return;
                    writer.write(id==null?new byte[]{0x0f,0,0,0,0}:
                        ByteBuffer.allocate(21).put((byte)0x10).putInt(16).put(id).array());
                    writer.flush();
                    flushed=true;
                }
                if(notify!=null)notify.accept(id);
            }catch(IOException|RuntimeException failed){close.run();}
        },"padside lock").start();
    }

    void readerEnded(){
        // A destroyed decoder may exit before the UI has finished checking.
        if(!ending || flushed)close.run();
    }
}
