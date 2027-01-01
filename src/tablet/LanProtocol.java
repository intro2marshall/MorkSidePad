package local.padside.touch;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.math.BigInteger;
import java.net.InetAddress;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.AlgorithmParameters;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.MessageDigest;
import java.security.PublicKey;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECParameterSpec;
import java.security.spec.ECPoint;
import java.security.spec.ECPublicKeySpec;
import java.util.Arrays;

/** Fixed-length pairing envelope and a per-connection, signed TLS challenge. */
final class LanProtocol {
    static final int PING=0x50, VIDEO=0x56, VIDEO_FAST=0x57, DEFAULT_PORT=47846;
    static final int RESUME=0x58, RESUME_FAST=0x59;
    private static final SecureRandom RANDOM=new SecureRandom();
    private LanProtocol(){}

    static boolean validRequest(String id,int port,int expected){
        return port==expected && port>1024 && port<=65535 && id!=null &&
            id.length()==32 && id.matches("[0-9a-f]{32}");
    }

    private static int privatePrefix(byte[] a){
        if(a.length!=4)return 0;
        int hi=a[0]&255,lo=a[1]&255;
        if(hi==10)return 8;
        if(hi==172 && lo>=16 && lo<=31)return 12;
        if(hi==192 && lo==168)return 16;
        return 0;
    }
    static boolean host(InetAddress ip,int prefix){
        byte[] a=ip.getAddress();
        int minimum=privatePrefix(a);
        if(minimum==0 || prefix<minimum || prefix>30)return false;
        int hosts=-1>>>prefix, index=ByteBuffer.wrap(a).getInt()&hosts;
        return index!=0 && index!=hosts;
    }
    static boolean peer(InetAddress local,int prefix,InetAddress remote){
        if(!host(local,prefix) || !host(remote,prefix) || local.equals(remote))return false;
        int mask=-1<<(32-prefix);
        return (ByteBuffer.wrap(local.getAddress()).getInt()&mask)==
               (ByteBuffer.wrap(remote.getAddress()).getInt()&mask);
    }
    static byte[] introduction(String id){
        return ("PW01"+id).getBytes(StandardCharsets.US_ASCII);
    }
    static byte[] reply(byte[] digest,InetAddress local,int port)throws IOException{
        if(digest.length!=32 || privatePrefix(local.getAddress())==0 || port<=1024 || port>65535)
            throw new IOException();
        return ByteBuffer.allocate(42).putInt(0x50414431).put(digest)
            .put(local.getAddress()).putShort((short)port).array();
    }
    static String service(byte[] digest){
        return serviceName("padside-",digest,6);
    }
    static String resumeService(byte[] id){
        if(id==null || id.length!=16 || Arrays.equals(id,new byte[16]))throw new IllegalArgumentException();
        return serviceName("padside-resume-",id,id.length);
    }
    private static String serviceName(String prefix,byte[] digest,int length){
        StringBuilder name=new StringBuilder(prefix);
        for(int i=0;i<length;i++){
            name.append(Character.forDigit((digest[i]>>4)&15,16));
            name.append(Character.forDigit(digest[i]&15,16));
        }
        return name.toString();
    }
    static PublicKey publicKey(byte[] raw)throws GeneralSecurityException{
        if(raw.length!=65 || raw[0]!=4)throw new GeneralSecurityException();
        AlgorithmParameters parameters=AlgorithmParameters.getInstance("EC");
        parameters.init(new ECGenParameterSpec("secp256r1"));
        ECPoint point=new ECPoint(new BigInteger(1,Arrays.copyOfRange(raw,1,33)),
            new BigInteger(1,Arrays.copyOfRange(raw,33,65)));
        return KeyFactory.getInstance("EC").generatePublic(
            new ECPublicKeySpec(point,parameters.getParameterSpec(ECParameterSpec.class)));
    }
    static void verify(PublicKey trusted,byte[] challenge,byte[] signature)throws GeneralSecurityException{
        Signature verify=Signature.getInstance("SHA256withECDSA");
        verify.initVerify(trusted);
        verify.update(challenge);
        if(!verify.verify(signature))throw new GeneralSecurityException();
    }
    interface VideoGate {boolean reserve()throws IOException;}
    interface Resume {boolean reserve(byte[] id)throws IOException;}
    interface ApprovalWindow {void setWaiting(boolean waiting)throws IOException;}
    static int authorize(PublicKey trusted,InputStream input,OutputStream out)
            throws IOException,GeneralSecurityException{
        return authorize(trusted,input,out,()->true);
    }
    static int authorize(PublicKey trusted,InputStream input,OutputStream out,VideoGate gate)
            throws IOException,GeneralSecurityException{
        return authorize(trusted,input,out,gate,null,null);
    }
    static int authorize(PublicKey trusted,InputStream input,OutputStream out,VideoGate gate,
                         byte[] expectedHint,ApprovalWindow window)
            throws IOException,GeneralSecurityException{
        return authorize(trusted,input,out,gate,expectedHint,window,null);
    }
    static int authorize(PublicKey trusted,InputStream input,OutputStream out,VideoGate gate,
                         byte[] expectedHint,ApprovalWindow window,Resume resume)
            throws IOException,GeneralSecurityException{
        DataInputStream in=new DataInputStream(input);
        byte[] challenge=new byte[36];
        RANDOM.nextBytes(challenge);
        ByteBuffer.wrap(challenge).putInt(0x50535731);
        out.write(challenge);
        out.flush();
        int n=in.readUnsignedShort();
        // A known public identifier may request extra time for the Mac's
        // keychain prompt. It never authenticates a peer or reserves video.
        boolean waiting=n==0;
        if(waiting){
            if(expectedHint==null || expectedHint.length!=32 || window==null)throw new IOException();
            byte[] hint=new byte[32];
            in.readFully(hint);
            if(!MessageDigest.isEqual(expectedHint,hint))throw new IOException();
            window.setWaiting(true);
            n=in.readUnsignedShort();
        }
        if(n<8 || n>72)throw new IOException();
        byte[] signature=new byte[n];
        in.readFully(signature);
        if(waiting)window.setWaiting(false);
        verify(trusted,challenge,signature);
        out.write(new byte[]{'O','K','0','1'});
        out.flush();
        int command=in.readUnsignedByte();
        // Keep the wire reply ahead of the video HELLO, but after the UI has
        // reserved its receiver slot. A busy endpoint may still answer a ping.
        if(command==RESUME || command==RESUME_FAST){
            if(resume==null)throw new IOException();
            byte[] id=new byte[16];
            in.readFully(id);
            if(Arrays.equals(id,new byte[16]) || !resume.reserve(id))throw new IOException();
        }else if(command==VIDEO || command==VIDEO_FAST){
            if(!gate.reserve())throw new IOException();
        }else if(command!=PING)throw new IOException();
        out.write(command);
        out.flush();
        return command;
    }
}
