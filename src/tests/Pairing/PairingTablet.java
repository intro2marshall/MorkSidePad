package local.padside.touch;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetAddress;
import java.security.GeneralSecurityException;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.spec.ECGenParameterSpec;
import java.util.Arrays;
import java.util.Collections;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import sun.security.tools.keytool.CertAndKeyGen;
import sun.security.x509.X500Name;

/** Test process only. No file-backed key or physical network interface is used. */
final class PairingTablet {
    static void check(boolean ok){if(!ok)throw new AssertionError();}
    static byte[] point()throws Exception{
        KeyPairGenerator gen=KeyPairGenerator.getInstance("EC");
        gen.initialize(new ECGenParameterSpec("secp256r1"));
        byte[] encoded=gen.generateKeyPair().getPublic().getEncoded();
        return Arrays.copyOfRange(encoded,encoded.length-65,encoded.length);
    }
    static void hosts()throws Exception{
        byte[] a=point(),b=point();
        String old=LanPairHosts.encode(a);
        String aID=LanPairHosts.identifier(a),bID=LanPairHosts.identifier(b);
        LanPairHosts list=new LanPairHosts(Collections.emptySet(),old);
        check(list.entries().size()==1 && list.selectedId().equals(aID));
        check(list.remember(b,1) && list.selectedId().equals(bID));
        check(list.entries().get(0).name.startsWith("MacBook Air · "));
        check(list.remember(a) && list.entries().size()==2);
        check(list.rename(aID,"   我的 Mac\n|\u202e   "));
        check(list.entries().get(0).name.equals("我的 Mac"));
        check(list.select(bID) && !list.select("missing"));
        check(list.selectedKey().equals(LanPairHosts.encode(b)));
        Set<String> persisted=list.records();persisted.add("malformed");
        list=new LanPairHosts(persisted,list.selectedKey());
        check(list.entries().size()==2 && list.selectedId().equals(bID));
        check(list.forget(bID) && list.selectedKey()==null);
        check(!list.forget(bID) && list.select(aID) && list.selectedKey().equals(old));
        check(!list.remember(new byte[65]));
        for(int i=1;i<16;i++)check(list.remember(point()));
        check(!list.remember(b) && list.entries().size()==16);
        check(list.remember(a) && list.selectedId().equals(aID));
        check(new LanPairHosts(Collections.emptySet(),"broken").selectedId().isEmpty());
        check(new LanPairHosts(list.records(),null).selectedKey()==null);
        for(int i=0;i<100;i++)check(LanPairProtocol.invitation().matches("morkpair-[1-9][0-9]{5}"));
        try{LanPairProtocol.transcript(new byte[36],new byte[32],a);throw new AssertionError();}
        catch(GeneralSecurityException invalid){}
    }
    static void transactions()throws Exception{
        var context=new android.content.Context();
        byte[] first=point(),next=point();
        String firstId=LanPairHosts.identifier(first),nextId=LanPairHosts.identifier(next);
        int oldPort=47846,newPort=49845;
        context.prefs.edit().putString("peer",LanPairHosts.encode(first)).putInt("listenPort",oldPort).commit();
        LanPairStore state=new LanPairStore(context);
        check(state.paired() && Arrays.equals(state.selected(),first));
        check(!state.remember(first,oldPort,false,0,()->{},()->{}));
        check(context.prefs.contains("knownComputersV2"));
        try{state.remember(next,newPort,false,1,()->{},()->{});throw new AssertionError();}
        catch(IOException expected){}
        check(state.port()==oldPort && Arrays.equals(state.selected(),first));
        try{
            state.remember(next,newPort,true,1,()->{},()->{
                check(state.selected()==null && !state.paired());
                check(state.snapshot().selectedId().equals(firstId));
                check(!state.edit(list->list.forget(firstId)));
                throw new IOException("synthetic peer disconnected");
            });
            throw new AssertionError();
        }catch(IOException expected){}
        check(state.port()==oldPort && Arrays.equals(state.selected(),first));
        check(state.snapshot().entries().size()==1);
        try{state.remember(next,newPort,true,1,()->{throw new IOException();},()->{});throw new AssertionError();}
        catch(IOException expected){}
        check(Arrays.equals(state.selected(),first));
        context.prefs.failNext=true;
        try{state.remember(next,newPort,true,1,()->{},()->{});throw new AssertionError();}
        catch(IOException expected){}
        check(state.port()==oldPort && Arrays.equals(state.selected(),first));
        check(state.remember(next,newPort,true,1,()->{},()->{}));
        check(state.port()==newPort && Arrays.equals(state.selected(),next));
        context.prefs.failNext=true;
        check(!state.edit(list->list.forget(nextId)));
        check(state.paired() && Arrays.equals(state.selected(),next));
        check(state.edit(list->list.rename(nextId,"Office")));
        check(!state.remember(next,newPort,true,2,()->{},()->{}));
        check(state.snapshot().entries().get(0).name.equals("Office"));
        check(state.edit(list->list.forget(nextId)));
        check(!state.paired() && state.selected()==null && state.snapshot().entries().size()==1);
        check(state.edit(list->list.select(firstId)));
        check(state.paired() && Arrays.equals(state.selected(),first));
        check(state.edit(list->list.forget(firstId)));
        check(!state.paired() && state.snapshot().entries().isEmpty() && state.port()==LanProtocol.DEFAULT_PORT);
    }
    static byte[] command(LanPairReturn proof,int port,int fps){
        return java.nio.ByteBuffer.allocate(23).putInt(0x55534231).put(proof.wifi(),37,16)
                .putShort((short)port).put((byte)fps).array();
    }
    static void returns()throws Exception{
        CompletableFuture<Boolean> waiting=new CompletableFuture<>();
        try{
            LanPairProtocol.awaitDecision(waiting,55_000,ms->{throw new IOException("closed peer");});
            throw new AssertionError();
        }catch(IOException expected){check(!waiting.isDone());}
        try{
            LanPairProtocol.awaitDecision(waiting,55_000,ms->waiting.complete(false));
            throw new AssertionError();
        }catch(IOException expected){check(!waiting.get());}
        CompletableFuture<Boolean> allowed=new CompletableFuture<>();
        LanPairProtocol.awaitDecision(allowed,55_000,ms->allowed.complete(true));
        check(allowed.get());
        try{
            LanPairProtocol.awaitDecision(allowed,0,ms->{throw new AssertionError();});
            throw new AssertionError();
        }catch(IOException expected){}
        String route="0123456789abcdef0123456789abcdef";
        check(!LanPairReturn.validRoute(null) && !LanPairReturn.validRoute(route+"0"));
        check(!LanPairReturn.validRoute(route.toUpperCase(java.util.Locale.ROOT)));
        check(!LanPairReturn.validRoute(" "+route.substring(1)));
        for(int mode=0;mode<12;mode++){
            LanPairReturn proof=new LanPairReturn(route,1_000);
            check(proof.wifi().length==53 && proof.greeting().length==52);
            check(Arrays.equals(proof.wifi(),21,37,proof.greeting(),36,52));
            check(!Arrays.equals(proof.wifi(),21,37,proof.wifi(),37,53));
            int port=mode==0?1024:mode==1?0:mode==11?1025:65535;
            int fps=mode==2?29:mode==3?145:mode==4?255:mode==9?30:mode==10?144:0;
            byte[] input=command(proof,port,fps);
            if(mode==5)input[0]=0;
            if(mode==6)input[6]^=1;
            if(mode==7)input=Arrays.copyOf(input,22);
            var received=proof.consume(input,mode==8?21_000:20_999);
            check((received!=null)==(mode>=9));
            if(received!=null)check(received.port==port && received.rate==fps);
            check(proof.consume(command(proof,65535,60),20_999)==null);
        }
    }
    static void wired(String route,int port,String mode)throws Exception{
        // One process-private pipe stands for the already authenticated
        // stream. The second channel uses an actual loopback USBListener.
        LanPairReturn proof=new LanPairReturn(route,0);
        byte[] tls=proof.wifi(),greeting=proof.greeting();
        if(mode.equals("otherSocket"))tls[5]^=1;
        if(mode.equals("wrongProof"))greeting[36]^=1;
        System.out.write(tls);System.out.flush();
        try(var peer=new java.net.Socket(InetAddress.getByAddress(new byte[]{127,0,0,1}),port)){
            peer.setSoTimeout(5500);
            peer.getOutputStream().write(greeting);
            byte[] request=peer.getInputStream().readNBytes(23);
            boolean asked=Set.of("accepted","declined","lostReceipt","disconnected").contains(mode);
            check((request.length==23)==asked);
            if(!asked){check(request.length==0);return;}
            var parsed=proof.consume(request,1);
            check(parsed!=null && parsed.port==52486 && parsed.rate==120);
            if(mode.equals("lostReceipt"))return;
            peer.getOutputStream().write(mode.equals("declined")?0:1);
        }
    }
    public static void main(String[] cases)throws Exception{
        if(cases.length==4 && cases[0].equals("--wired")){
            wired(cases[1],Integer.parseInt(cases[2]),cases[3]);return;
        }
        returns();
        hosts();
        transactions();
        CertAndKeyGen keys=new CertAndKeyGen("EC","SHA256withECDSA");
        keys.generate(256);
        var cert=keys.getSelfCertificate(new X500Name("CN=PairingFixture"),600);
        var store=KeyStore.getInstance("PKCS12");
        store.load(null,null);
        store.setKeyEntry("fixture",keys.getPrivateKey(),new char[0],new java.security.cert.Certificate[]{cert});
        var km=KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        km.init(store,new char[0]);
        var ctx=SSLContext.getInstance("TLSv1.3");
        ctx.init(km.getKeyManagers(),new TrustManager[0],null);
        var loop=InetAddress.getByAddress(new byte[]{127,0,0,1});
        byte[] fingerprint=MessageDigest.getInstance("SHA-256").digest(cert.getEncoded());
        try(var server=(SSLServerSocket)ctx.getServerSocketFactory().createServerSocket(0,1,loop)){
            server.setEnabledProtocols(new String[]{"TLSv1.3"});
            server.setSoTimeout(10000);
            DataOutputStream signals=new DataOutputStream(System.out);
            signals.writeShort(server.getLocalPort());
            signals.flush();
            for(String scenario:cases)try(var socket=(SSLSocket)server.accept()){
                socket.setSoTimeout(6500);
                boolean reached=false;
                try{
                    socket.startHandshake();
                    if(scenario.equals("otherProtocol")){
                        socket.getOutputStream().write(new byte[36]);
                        continue;
                    }
                    LanPairProtocol.Accepted approved=LanPairProtocol.pair(new DataInputStream(socket.getInputStream()),
                        socket.getOutputStream(),fingerprint,new LanPairProtocol.Consent(){
                            @Override public void display(String id,String comparison)throws IOException{
                                check(id.matches("[A-F0-9]{12}"));
                                check(comparison.matches("[A-F0-9]{4}( [A-F0-9]{4}){3}"));
                                // Synthetic comparison exchanged through a private pipe only.
                                signals.writeBytes(comparison);
                                signals.flush();
                            }
                            @Override public void awaitConfirmation()throws IOException{
                                if(scenario.equals("tabletReject"))throw new IOException();
                                CompletableFuture<Boolean> decision=new CompletableFuture<>();
                                if(scenario.equals("macCancelWaiting")){
                                    signals.write(9);
                                    signals.flush();
                                    long start=System.nanoTime();
                                    try{LanPairProtocol.awaitDecision(decision,4500,socket);throw new AssertionError();}
                                    catch(IOException closed){
                                        check(System.nanoTime()-start<1_500_000_000L);
                                        check(!decision.isDone());
                                        throw closed;
                                    }
                                }
                                if(scenario.equals("accepted")){
                                    CompletableFuture.delayedExecutor(370,java.util.concurrent.TimeUnit.MILLISECONDS)
                                            .execute(()->decision.complete(true));
                                }else decision.complete(true);
                                LanPairProtocol.awaitDecision(decision,4500,socket);
                            }
                        });
                    reached=true;
                    check(approved.point.length==65 && approved.family>=0 && approved.family<=7);
                    byte[] address=new byte[]{(byte)192,(byte)168,42,scenario.equals("wrongReceipt")?(byte)17:(byte)15};
                    byte[] reply=LanPairProtocol.receipt(fingerprint,InetAddress.getByAddress(address),server.getLocalPort(),"Test Tablet");
                    socket.getOutputStream().write(reply,0,8);
                    socket.getOutputStream().flush();
                    socket.getOutputStream().write(reply,8,reply.length-8);
                    socket.getOutputStream().flush();
                }catch(IOException|GeneralSecurityException expected){
                    if(scenario.equals("accepted")||scenario.equals("wrongReceipt"))throw expected;
                }
                check(reached==(scenario.equals("accepted")||scenario.equals("wrongReceipt")));
            }
        }
    }
}
