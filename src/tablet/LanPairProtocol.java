package local.padside.touch;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.nio.ByteBuffer;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.PublicKey;
import java.security.SecureRandom;

/**
 * First pairing on an isolated TLS 1.3 listener. No media or input is accepted
 * there. Both screens compare the same SHA-256 fingerprint of the fresh
 * challenge, the tablet's exact TLS certificate and the Mac signing key.
 * The Mac proves possession only after the user approves on its screen.
 */
final class LanPairProtocol {
    private static final SecureRandom RANDOM=new SecureRandom();

    interface Consent {
        void display(String id,String comparison)throws IOException;
        void awaitConfirmation()throws IOException;
    }

    interface Watch {
        void waitForSilence(int timeoutMs)throws IOException;
    }
    // No additional bytes are valid while the Mac is waiting for approval.
    // Observe an EOF, protocol violation or local cancellation promptly instead
    // of leaving a stale prompt blocking the next invitation.
    static void awaitDecision(CompletableFuture<Boolean> decision,long timeoutMs,Watch peer)throws IOException{
        long until=System.nanoTime()+TimeUnit.MILLISECONDS.toNanos(timeoutMs);
        while(!decision.isDone()){
            long left=until-System.nanoTime();
            if(left<=0 || Thread.currentThread().isInterrupted())throw new IOException();
            peer.waitForSilence((int)Math.max(1,Math.min(180,TimeUnit.NANOSECONDS.toMillis(left))));
        }
        if(!decision.getNow(false) || System.nanoTime()>=until)throw new IOException();
        peer.waitForSilence(2);
    }
    static void awaitDecision(CompletableFuture<Boolean> decision,long timeoutMs,Socket peer)throws IOException{
        int old=peer.getSoTimeout();
        try{
            awaitDecision(decision,timeoutMs,ms->{
                peer.setSoTimeout(ms);
                try{
                    peer.getInputStream().read();
                    throw new IOException();
                }catch(SocketTimeoutException quiet){
                    // The authenticated Mac is waiting for ACK1.
                }
            });
        }finally{if(!peer.isClosed())peer.setSoTimeout(old);}
    }

    static String invitation(){
        // An ephemeral locator, public on the local network. Never an authenticator.
        return "morkpair-"+(100000+RANDOM.nextInt(900000));
    }
    static String hex(byte[] digest,int count) {
        final String alphabet="0123456789ABCDEF";
        StringBuilder text=new StringBuilder(count*2);
        for(int i=0;i<count;i++)
            text.append(alphabet.charAt((digest[i]&255)>>>4)).append(alphabet.charAt(digest[i]&15));
        return text.toString();
    }
    static String comparison(byte[] transcript)throws GeneralSecurityException {
        String value=hex(MessageDigest.getInstance("SHA-256").digest(transcript),8);
        return value.substring(0,4)+" "+value.substring(4,8)+" "+value.substring(8,12)+" "+value.substring(12);
    }
    static byte[] transcript(byte[] nonce,byte[] fingerprint,byte[] point)throws GeneralSecurityException {
        if(nonce.length!=36 || ByteBuffer.wrap(nonce).getInt()!=0x4D535031 || fingerprint.length!=32)
            throw new GeneralSecurityException();
        LanProtocol.publicKey(point);
        return ByteBuffer.allocate(133).put(nonce).put(fingerprint).put(point).array();
    }
    private static void send(OutputStream out,String message)throws IOException{
        out.write(message.getBytes(StandardCharsets.US_ASCII));
        out.flush();
    }

    static final class Accepted {
        final byte[] point;
        final int family;
        Accepted(byte[] point,int family){this.point=point;this.family=family;}
    }
    static byte[] receipt(byte[] fingerprint,java.net.InetAddress ip,int port,String label)throws IOException{
        String model=label==null?"":label.trim();
        if(!model.matches("[\\p{L}\\p{N} _().+-]+") || model.getBytes(StandardCharsets.UTF_8).length>64)
            model="Android 平板";
        byte[] value=model.getBytes(StandardCharsets.UTF_8);
        return ByteBuffer.allocate(43+value.length).put(LanProtocol.reply(fingerprint,ip,port))
            .put((byte)value.length).put(value).array();
    }

    static Accepted pair(DataInputStream in,OutputStream out,byte[] fingerprint,Consent consent)
            throws IOException,GeneralSecurityException{
        byte[] nonce=new byte[36];
        RANDOM.nextBytes(nonce);
        ByteBuffer.wrap(nonce).putInt(0x4D535031); // MSP1, not PSW1 or PSA1
        out.write(nonce);
        out.flush();
        if(in.readInt()!=0x4D534531)throw new IOException(); // MSE1
        byte[] point=new byte[65];
        in.readFully(point);
        PublicKey candidate=LanProtocol.publicKey(point);
        byte[] transcript=transcript(nonce,fingerprint,point);
        consent.display(LanPairHosts.identifier(point),comparison(transcript));
        send(out,"CMP1");
        if(in.readInt()!=0x4D4F4B31)throw new IOException(); // MOK1
        int n=in.readUnsignedShort();
        if(n<8 || n>72)throw new IOException();
        byte[] signature=new byte[n];
        in.readFully(signature);
        LanProtocol.verify(candidate,transcript,signature);
        consent.awaitConfirmation();
        send(out,"ACK1");
        // A Mac that cancelled or left this screen cannot complete the pairing.
        if(in.readInt()!=0x53594E31)throw new IOException(); // SYN1
        return new Accepted(point,in.readUnsignedByte());
    }

    private LanPairProtocol(){}
}
