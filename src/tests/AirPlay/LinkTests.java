package local.padside.touch;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PublicKey;
import java.security.Signature;
import java.security.spec.ECGenParameterSpec;
import java.util.Arrays;

// In-memory frames and ephemeral identities only. No Android state or sockets.
final class LinkTests {
    private static int total;
    private static void check(boolean ok){
        if(!ok)throw new AssertionError("AirTouch check "+total);
        total++;
    }
    private interface Attempt {void run()throws Exception;}
    private static void reject(Attempt action)throws Exception{
        try{action.run();throw new AssertionError("Accepted invalid AirTouch frame "+total);}
        catch(IOException|GeneralSecurityException expected){total++;}
    }
    private static byte[] ascii(String s){return s.getBytes(StandardCharsets.US_ASCII);}
    private static DataInputStream input(byte[] bytes){return new DataInputStream(new ByteArrayInputStream(bytes));}
    private static byte[] exchange(KeyPair signer,PublicKey expected,boolean video)throws Exception{
        ByteArrayOutputStream reply=new ByteArrayOutputStream();
        InputStream mac=new InputStream(){
            ByteArrayInputStream packet;
            @Override public int read()throws IOException{
                if(packet==null){
                    byte[] challenge=reply.toByteArray();
                    check(challenge.length==36&&Arrays.equals(Arrays.copyOf(challenge,4),ascii("PSA1")));
                    if(video)challenge[2]='W';
                    try{
                        Signature signed=Signature.getInstance("SHA256withECDSA");
                        signed.initSign(signer.getPrivate());signed.update(challenge);
                        byte[] der=signed.sign();
                        packet=new ByteArrayInputStream(ByteBuffer.allocate(2+der.length)
                            .putShort((short)der.length).put(der).array());
                    }catch(GeneralSecurityException e){throw new IOException(e);}
                }
                return packet.read();
            }
        };
        try{
            AirTouchLink.authorize(expected,new DataInputStream(mac),reply);
        }catch(IOException|GeneralSecurityException rejected){
            check(reply.size()==36);
            throw rejected;
        }
        byte[] data=reply.toByteArray();
        check(data.length==40&&Arrays.equals(Arrays.copyOfRange(data,36,40),ascii("OKA1")));
        return Arrays.copyOf(data,36);
    }
    public static void main(String[] args)throws Exception{
        for(int port:new int[]{1025,47847,65535}){
            ByteBuffer hint=ByteBuffer.wrap(AirTouchLink.hint(port));
            check(hint.remaining()==6&&hint.getInt()==0x50534131&&(hint.getShort()&65535)==port);
        }
        for(int port:new int[]{-1,0,1024,65536})reject(()->AirTouchLink.hint(port));
        byte[] host=new byte[32];Arrays.fill(host,(byte)0x23);
        byte[] frames=ByteBuffer.allocate(40).put(ascii("ARMA")).put(host).put(ascii("LINK")).array();
        DataInputStream incoming=input(frames);
        check(Arrays.equals(host,AirTouchLink.readHost(incoming)));
        AirTouchLink.readLinked(incoming);check(incoming.available()==0);
        for(int i=0;i<36;i++){
            byte[] partial=Arrays.copyOf(frames,i);
            reject(()->AirTouchLink.readHost(input(partial)));
        }
        reject(()->AirTouchLink.readHost(input(ByteBuffer.allocate(36).put(ascii("ARMA")).array())));
        for(String invalid:new String[]{"FAIL","OKA1","ARMA","LINK","L","LIN",""}){
            reject(()->AirTouchLink.readHost(input(ascii(invalid))));
            if(!invalid.equals("LINK"))reject(()->AirTouchLink.readLinked(input(ascii(invalid))));
        }
        InetAddress v4=InetAddress.getByName("192.168.5.3");
        check(AirTouchLink.scoped(v4,4).equals(v4));
        InetAddress link=InetAddress.getByName("fe80::1");
        Inet6Address address=(Inet6Address)AirTouchLink.scoped(link,9);
        check(address.getScopeId()==9&&address.equals(link));
        check(((Inet6Address)AirTouchLink.scoped(address,9)).getScopeId()==9);
        reject(()->AirTouchLink.scoped(address,8));
        reject(()->AirTouchLink.scoped(link,0));
        KeyPairGenerator gen=KeyPairGenerator.getInstance("EC");
        gen.initialize(new ECGenParameterSpec("secp256r1"));
        KeyPair expected=gen.generateKeyPair();
        PublicKey key=expected.getPublic();
        check(!Arrays.equals(exchange(expected,key,false),exchange(expected,key,false)));
        reject(()->exchange(gen.generateKeyPair(),key,false));
        reject(()->exchange(expected,key,true));
        for(byte[] invalid:new byte[][]{{},{0},{0,0},{0,7},{0,73},{0,70,0}}){
            ByteArrayOutputStream reply=new ByteArrayOutputStream();
            reject(()->AirTouchLink.authorize(key,input(invalid),reply));
            check(reply.size()==36);
        }
        System.out.println("PASS AirPlay touch: "+total+" UDP offers, IPv6 zones, signed challenges and binding responses.");
    }
}
