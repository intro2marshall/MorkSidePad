package local.padside.touch;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.nio.ByteBuffer;
import java.security.GeneralSecurityException;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PublicKey;
import java.security.Signature;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.util.Arrays;

/** Memory-only protocol round trips. No network, persistent credentials, user data or Android runtime. */
public final class AndroidLanTests {
    private static int checks;
    private static void check(boolean ok){
        if(!ok)throw new AssertionError("Wireless invariant "+checks);
        ++checks;
    }
    private static InetAddress ip(int a,int b,int c,int d)throws Exception{
        return InetAddress.getByAddress(new byte[]{(byte)a,(byte)b,(byte)c,(byte)d});
    }
    private static byte[] point(KeyPair keys){
        ECPublicKey key=(ECPublicKey)keys.getPublic();
        byte[] raw=new byte[65];raw[0]=4;
        byte[] x=key.getW().getAffineX().toByteArray(),y=key.getW().getAffineY().toByteArray();
        int nx=Math.min(32,x.length),ny=Math.min(32,y.length);
        System.arraycopy(x,x.length-nx,raw,33-nx,nx);
        System.arraycopy(y,y.length-ny,raw,65-ny,ny);
        return raw;
    }
    private static void roundTrip(KeyPair peer,PublicKey trusted,int command,boolean expected)
            throws Exception{
        roundTrip(peer,trusted,command,expected,null);
    }
    private static void roundTrip(KeyPair peer,PublicKey trusted,int command,boolean expected,Boolean reserve)
            throws Exception{
        ByteArrayOutputStream reply=new ByteArrayOutputStream();
        InputStream client=new InputStream(){
            ByteArrayInputStream packet;
            @Override public int read()throws IOException{
                if(packet==null){
                    byte[] challenge=reply.toByteArray();
                    check(challenge.length==36 && ByteBuffer.wrap(challenge).getInt()==0x50535731);
                    try{
                        Signature signature=Signature.getInstance("SHA256withECDSA");
                        signature.initSign(peer.getPrivate());
                        signature.update(challenge);
                        byte[] signed=signature.sign();
                        packet=new ByteArrayInputStream(ByteBuffer.allocate(3+signed.length)
                            .putShort((short)signed.length).put(signed).put((byte)command).array());
                    }catch(GeneralSecurityException e){throw new IOException();}
                }
                if(packet.available()==1)check(reply.size()==40);
                return packet.read();
            }
        };
        try{
            int mode=reserve==null ? LanProtocol.authorize(trusted,client,reply)
                : LanProtocol.authorize(trusted,client,reply,()->{
                    check((command==LanProtocol.VIDEO || command==LanProtocol.VIDEO_FAST) && reply.size()==40);
                    return reserve;
                });
            check(expected && mode==command);
            byte[] result=reply.toByteArray();
            check(result.length==41 && result[40]==command && ByteBuffer.wrap(result,36,4).getInt()==0x4f4b3031);
        }catch(IOException|GeneralSecurityException rejected){
            check(!expected);
            check(reply.size()==(peer.getPublic().equals(trusted)?40:36));
        }
    }
    public static void main(String[] args)throws Exception{
        String id=String.format("%032x",42);
        check(LanProtocol.validRequest(id,1025,1025));
        check(LanProtocol.validRequest(id,65535,65535));
        check(!LanProtocol.validRequest(id,1024,1024));
        check(!LanProtocol.validRequest(id,65536,65536));
        check(!LanProtocol.validRequest(id,1025,1026));
        for(String invalid:new String[]{null,"",id.substring(1),id+"a",id.toUpperCase(),id.substring(1)+"g"})
            check(!LanProtocol.validRequest(invalid,1234,1234));
        check(LanProtocol.introduction(id).length==36);
        check(ByteBuffer.wrap(LanProtocol.introduction(id)).getInt()==0x50573031);
        InetAddress local=ip(192,168,8,87);
        check(LanProtocol.peer(local,24,ip(192,168,8,2)));
        check(LanProtocol.peer(ip(172,16,1,1),12,ip(172,31,8,4)));
        check(LanProtocol.peer(ip(10,0,0,1),8,ip(10,3,2,1)));
        check(!LanProtocol.peer(local,24,local));
        check(!LanProtocol.peer(local,24,ip(192,168,9,4)));
        check(!LanProtocol.peer(local,24,ip(192,168,8,255)));
        check(!LanProtocol.peer(local,24,ip(192,168,8,0)));
        check(!LanProtocol.peer(local,25,ip(192,168,8,230)));
        check(!LanProtocol.host(local,15));
        check(!LanProtocol.host(local,31));
        check(!LanProtocol.host(InetAddress.getByAddress(new byte[16]),24));
        for(InetAddress blocked:new InetAddress[]{ip(0,0,0,0),ip(127,0,0,1),ip(172,15,4,3),
                ip(172,32,0,2),ip(169,254,4,5),ip(100,64,0,1),ip(192,0,2,7),ip(224,1,1,1)})
            check(!LanProtocol.host(blocked,24));
        byte[] digest=new byte[32];
        Arrays.fill(digest,(byte)0xab);
        ByteBuffer payload=ByteBuffer.wrap(LanProtocol.reply(digest,local,LanProtocol.DEFAULT_PORT));
        check(payload.remaining()==42 && payload.getInt()==0x50414431);
        byte[] copy=new byte[32],address=new byte[4];
        payload.get(copy).get(address);
        check(Arrays.equals(copy,digest) && Arrays.equals(address,local.getAddress()));
        check((payload.getShort()&65535)==47846 && !payload.hasRemaining());
        check(LanProtocol.service(digest).equals("padside-abababababab"));
        KeyPairGenerator gen=KeyPairGenerator.getInstance("EC");
        gen.initialize(new ECGenParameterSpec("secp256r1"));
        KeyPair peer=gen.generateKeyPair();
        PublicKey trusted=LanProtocol.publicKey(point(peer));
        check(peer.getPublic().equals(trusted));
        for(byte[] invalid:new byte[][]{new byte[0],new byte[64],new byte[65],new byte[66]}){
            try{LanProtocol.publicKey(invalid);throw new AssertionError();}
            catch(GeneralSecurityException expected){++checks;}
        }
        roundTrip(peer,trusted,LanProtocol.PING,true);
        roundTrip(peer,trusted,LanProtocol.VIDEO,true);
        roundTrip(peer,trusted,LanProtocol.VIDEO_FAST,true,true);
        roundTrip(peer,trusted,LanProtocol.VIDEO_FAST,false,false);
        roundTrip(peer,trusted,LanProtocol.VIDEO,true,true);
        roundTrip(peer,trusted,LanProtocol.VIDEO,false,false);
        roundTrip(peer,trusted,LanProtocol.PING,true,false);
        roundTrip(peer,trusted,1,false);
        roundTrip(gen.generateKeyPair(),trusted,LanProtocol.VIDEO,false);
        // A matching public identifier alone must never grant access. Reject
        // malformed requests and duplicates before the VIDEO gate is reached.
        for(int i=0;i<4;i++){
            byte[] hint=new byte[32];
            byte[] request=new byte[]{0,0};
            if(i!=0)request=ByteBuffer.allocate(70).putShort((short)0).put(hint).array();
            if(i==1)request[9]=1;
            if(i==3)request[35]=8;
            int[] waits={0};
            ByteArrayOutputStream output=new ByteArrayOutputStream();
            try{
                LanProtocol.authorize(trusted,new ByteArrayInputStream(request),output,
                    ()->{throw new AssertionError();},hint,value->{if(value)waits[0]++;});
                throw new AssertionError();
            }catch(IOException|GeneralSecurityException expected){
                check(output.size()==36 && waits[0]==(i<2 ? 0:1));
            }
        }
        for(byte[] invalid:new byte[][]{new byte[0],new byte[1],new byte[]{0,0},new byte[]{0,73},new byte[]{0,70,1}}){
            ByteArrayOutputStream output=new ByteArrayOutputStream();
            try{
                LanProtocol.authorize(trusted,new ByteArrayInputStream(invalid),output);
                throw new AssertionError();
            }catch(IOException|GeneralSecurityException expected){check(output.size()==36);}
        }
        System.out.println("PASS Android LAN: "+checks+" Wi-Fi scope, pairing, service name, signed ping/video and rejection checks.");
    }
}
