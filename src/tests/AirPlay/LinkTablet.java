package local.padside.touch;

import java.io.*;
import java.net.*;
import java.security.*;
import java.util.Arrays;
import javax.net.ssl.*;
import sun.security.tools.keytool.CertAndKeyGen;
import sun.security.x509.X500Name;

// A fresh in-memory identity per run. The Java process only listens on
// loopback and exercises the tablet's actual framing and trust checks.
final class LinkTablet {
    private static void check(boolean condition){if(!condition)throw new AssertionError();}
    public static void main(String[] args)throws Exception{
        var keys=new CertAndKeyGen("EC","SHA256withECDSA");
        keys.generate(256);
        var cert=keys.getSelfCertificate(new X500Name("CN=PadFixture"),600);
        var store=KeyStore.getInstance("PKCS12");
        store.load(null,null);
        store.setKeyEntry("test",keys.getPrivateKey(),new char[0],new java.security.cert.Certificate[]{cert});
        var km=KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        km.init(store,new char[0]);
        var tls=SSLContext.getInstance("TLSv1.3");
        tls.init(km.getKeyManagers(),new TrustManager[0],null);
        var pipe=new DataInputStream(System.in);
        var mac=LanProtocol.publicKey(pipe.readNBytes(65));
        var response=new DataOutputStream(System.out);
        response.write(MessageDigest.getInstance("SHA-256").digest(cert.getEncoded()));
        response.flush();
        for(int i=0;i<7;i++){
            int wakePort=pipe.readUnsignedShort();
            var loop=InetAddress.getByName(i%2==0?"127.0.0.1":"::1");
            try(var server=(SSLServerSocket)tls.getServerSocketFactory().createServerSocket(0,1,loop);
                var invite=new DatagramSocket(0,loop)){
                server.setSoTimeout(4500);
                server.setEnabledProtocols(new String[]{"TLSv1.3"});
                byte[] hint=AirTouchLink.hint(server.getLocalPort());
                invite.send(new DatagramPacket(hint,hint.length,loop,wakePort));
                try(var socket=(SSLSocket)server.accept()){
                    socket.setSoTimeout(3000);
                    if(i==0){
                        try{socket.startHandshake();check(socket.getInputStream().read()<0);}
                        catch(IOException expected){}
                        continue;
                    }
                    socket.startHandshake();
                    var in=new DataInputStream(socket.getInputStream());
                    var out=socket.getOutputStream();
                    if(i==1 || i==2){
                        var challenge=new byte[36];
                        new SecureRandom().nextBytes(challenge);
                        System.arraycopy((i==1?"PSW1":"PSA1").getBytes("US-ASCII"),0,challenge,0,4);
                        out.write(challenge);out.flush();
                        try{check(in.read()==-1);}catch(SSLException|SocketException ended){}
                        continue;
                    }
                    AirTouchLink.authorize(mac,in,out);
                    if(i==3){check(in.readInt()==0x4641494c);continue;} // FAIL before arm
                    var expected=new byte[32];
                    Arrays.fill(expected,(byte)7);
                    check(Arrays.equals(AirTouchLink.readHost(in),expected));
                    if(i==4)continue; // close while waiting
                    AirTouchLink.readLinked(in);
                }
            }
        }
    }
}
