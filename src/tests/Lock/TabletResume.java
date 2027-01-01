package local.padside.touch;

import java.io.*;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.security.*;
import java.util.Arrays;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;
import javax.net.ssl.SSLSocket;
import static local.padside.touch.Tablet.*;

// The Activity gates and Endpoint methods come from production (Tablet.sh).
// Simulate only the system events, Wi-Fi listener, clock and DNS publication.
final class TabletResume {
    static class Listener {
        final Gate owner=new Gate();
        final LanResume wake=new LanResume();
        boolean requested=true,paired=true,resumed=true,focused=true,destroyed;
        boolean paired(){return paired;}
        final class WiredReturn {
            boolean valid=true,cancelled;
            final java.net.Socket control=new java.net.Socket();
            final Runnable timeout=()->{};
            boolean matches(){return valid;}
        }
        WiredReturn returning;
        static class Timer {
            boolean isShutdown(){return false;}
            void execute(Runnable callback){callback.run();}
        }
        final Timer expiry=new Timer();
        void shut(java.net.Socket socket){try{socket.close();}catch(IOException failed){throw new AssertionError(failed);}}
        static class SystemClock {static long now;static long elapsedRealtime(){return now;}}
        static class Link {boolean same(Link route){return this==route;}}
        final Link network=new Link();
        Link wifi(){return network;}
        static class SSLServerSocket {int getLocalPort(){return 48277;}}
        String advertised;
        class Advert {
            void publish(Link link,int port,String name){
                check(link==network && port==48277 && advertised==null);
                advertised=name;
            }
            void withdraw(){check(advertised!=null);advertised=null;}
        }
        class Channel {
            final AtomicReference<SSLServerSocket> server=new AtomicReference<>(new SSLServerSocket());
            final AtomicReference<Advert> resumeAdvert=new AtomicReference<>();
            final AtomicReference<SSLSocket> pending=new AtomicReference<>();
            Link published=network;
            String session;
            Socket handed;
            byte[] resumeId;
        }
    }

    static byte[] sentId()throws Exception{
        CompletableFuture<byte[]> sent=new CompletableFuture<>();
        Client c=new Client(id->{
            if(calledOnUi())throw new AssertionError();
            sent.complete(id);
        });
        for(String invalid:new String[]{"PSWAKE0","PSWAKE011","PSLOCK01","PSWAKE02"})
            check(!LanScreenLock.wakeAdvertised(true,c.link,0x85,bytes(invalid)));
        check(LanScreenLock.wakeAdvertised(true,c.link,0x85,bytes("PSWAKE01")));
        check(!LanScreenLock.wakeAdvertised(false,c.link,0x85,bytes("PSWAKE01")));
        c.pause();check(!sent.isDone());
        c.off();c.tick(250);
        byte[] id=sent.get(2,TimeUnit.SECONDS);
        check(id.length==16 && !Arrays.equals(id,new byte[16]) && c.wrote.getCount()==0);
        check(Arrays.equals(c.sink.toByteArray(),ByteBuffer.allocate(21).put((byte)16).putInt(16).put(id).array()));
        c.tick(400);
        return id;
    }
    static boolean calledOnUi(){return Thread.currentThread()==Tablet.ui;}

    static void authorize(KeyPair signer,PublicKey trusted,int command,byte[] id,
                          LanProtocol.Resume gate,boolean accepted)throws Exception{
        ByteArrayOutputStream reply=new ByteArrayOutputStream();
        InputStream sender=new InputStream(){
            ByteArrayInputStream bytes;
            @Override public int read()throws IOException{
                if(bytes==null)try{
                    Signature sign=Signature.getInstance("SHA256withECDSA");
                    sign.initSign(signer.getPrivate());sign.update(reply.toByteArray());
                    byte[] sig=sign.sign();
                    bytes=new ByteArrayInputStream(ByteBuffer.allocate(3+sig.length+id.length)
                        .putShort((short)sig.length).put(sig).put((byte)command).put(id).array());
                }catch(GeneralSecurityException failure){throw new AssertionError(failure);}
                return bytes.read();
            }
        };
        try{
            int result=LanProtocol.authorize(trusted,sender,reply,()->{throw new AssertionError();},null,null,gate);
            check(accepted && result==command && reply.size()==41 && reply.toByteArray()[40]==command);
        }catch(GeneralSecurityException|IOException refused){
            check(!accepted && reply.size()==(signer.getPublic().equals(trusted)?40:36));
        }
    }

    static void run()throws Exception{
        byte[] id=sentId(),other=sentId();
        check(!Arrays.equals(id,other));
        CompletableFuture<byte[]> failed=new CompletableFuture<>();
        Client writeError=new Client(failed::complete);
        writeError.fail=true;writeError.off();
        check(writeError.closed.await(2,TimeUnit.SECONDS) && !failed.isDone());
        Client home=new Client(failed::complete);
        home.pause();home.tick(250);home.expectSilent();check(!failed.isDone());
        byte[] fixture=new byte[16];
        for(int i=0;i<fixture.length;i++)fixture[i]=(byte)(17*i);
        check(LanProtocol.resumeService(fixture).equals("padside-resume-00112233445566778899aabbccddeeff"));

        Receiver r=new Receiver();
        Gate page=r.owner;
        page.showing=false;page.interactive=false;
        Consumer<byte[]> late=r.lockSent();
        r.clearResume();late.accept(id);check(!r.wake.pending());
        r.lockSent().accept(id);
        check(r.wake.pending() && !r.wake.started());
        Listener.SystemClock.now=86_400_000; // a day locked, no expiry
        page.interactive=true;page.deviceLocked=true;r.refreshResume();check(r.advertised==null);
        page.deviceLocked=false;page.locked=true;r.refreshResume();check(r.advertised==null);
        page.locked=false;page.focused=false;r.refreshResume();check(r.advertised==null);
        page.focused=true;page.surface.valid=false;r.refreshResume();check(r.advertised==null);
        page.surface.valid=true;page.socket=tls.getSocketFactory().createSocket();
        r.refreshResume();check(r.advertised==null);
        page.socket.close();page.socket=null;
        page.writer=new Object();r.refreshResume();check(r.advertised==null);
        page.writer=null;page.foreground=false;r.refreshResume();check(r.advertised==null);
        page.foreground=true;r.current.published=null;r.refreshResume();check(r.advertised==null);
        r.current.published=r.network;r.refreshResume();
        check(r.wake.started() && r.advertised.equals(LanProtocol.resumeService(id)));
        page.focused=false;r.refreshResume();check(r.advertised==null);
        Listener.SystemClock.now+=59_999;
        page.focused=true;r.refreshResume();check(r.wake.matches(id,Listener.SystemClock.now));
        Listener.SystemClock.now++;r.refreshResume();
        check(!r.wake.pending() && r.advertised==null && page.ui.expiry==null);

        KeyPairGenerator gen=KeyPairGenerator.getInstance("EC");
        gen.initialize(256);
        KeyPair peer=gen.generateKeyPair();
        PublicKey trusted=peer.getPublic();
        LanProtocol.Resume invalid=tag->{throw new AssertionError();};
        authorize(gen.generateKeyPair(),trusted,0x58,id,invalid,false);
        authorize(peer,trusted,0x58,id,null,false);
        authorize(peer,trusted,0x59,new byte[16],invalid,false);
        authorize(peer,trusted,0x59,Arrays.copyOf(id,15),invalid,false);
        try(SSLSocket client=(SSLSocket)tls.getSocketFactory().createSocket()){
            r.current.pending.set(client);
            LanProtocol.Resume gate=tag->r.current.reserve(client,r.network,tag);
            for(int mode:new int[]{0x58,0x59}){
                r.lockSent().accept(id);check(r.advertised!=null);
                authorize(peer,trusted,mode,other,gate,false);
                page.locked=true;authorize(peer,trusted,mode,id,gate,false);
                page.locked=false;page.focused=false;authorize(peer,trusted,mode,id,gate,false);
                page.focused=true;check(page.reserved==null);
                authorize(peer,trusted,mode,id,gate,true);
                check(page.reserved==client && Arrays.equals(r.current.resumeId,id));
                r.clearResume();page.releaseLan(client);
                authorize(peer,trusted,mode,id,gate,false);
                check(r.advertised==null && page.reserved==null);
            }
        }
        r.lockSent().accept(id);r.paired=false;r.refreshResume();
        check(!r.wake.pending() && r.advertised==null);
        r.paired=true;r.destroyed=true;r.lockSent().accept(other);check(!r.wake.pending());
    }
}
