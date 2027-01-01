package local.padside.touch;

import java.io.*;
import java.net.*;
import java.security.*;
import java.util.Arrays;
import javax.net.ssl.*;
import sun.security.tools.keytool.CertAndKeyGen;
import sun.security.x509.X500Name;

// A synthetic in-memory tablet, restricted to loopback. No device, persisted
// identity, user certificate store or external DNS lookup is needed.
final class ClientTablet {
    private static void check(boolean value) { if (!value) throw new AssertionError(); }
    private static void control(DataInputStream in,byte[] expected)throws Exception{
        check(in.readUnsignedByte()==0x85&&in.readInt()==8);
        check(Arrays.equals(in.readNBytes(8),expected));
    }
    private static void notice(DataInputStream in,int mirror,int result,int action)throws Exception{
        control(in,new byte[]{'P','S','5','G',1,(byte)mirror,(byte)result,(byte)action});
    }
    private static void gesture(OutputStream out,int shape)throws Exception{
        out.write(new byte[]{3,0,0,0,7,9,(byte)shape,5,1,2,3,4});out.flush();
    }
    private static void button(OutputStream out,int action)throws Exception{
        out.write(new byte[]{3,0,0,0,7,10,(byte)action,1,1,2,3,4});out.flush();
    }
    private static void ping(OutputStream out,int step)throws Exception{
        out.write(new byte[]{5,0,0,0,8,0,0,0,0,0,0,0,(byte)step});out.flush();
    }
    private static void lockCapability(DataInputStream in)throws Exception{
        control(in,"PSWAKE01".getBytes("US-ASCII"));
        control(in,"PSLOCK01".getBytes("US-ASCII"));
    }
    // Simulate the one pending reservation; the wire parser and lock sender
    // themselves are the same Java classes as in the tablet app.
    private static final class Reservation implements LanProtocol.Resume {
        byte[] pending;
        int calls,accepted;
        public boolean reserve(byte[] id){
            calls++;
            if(pending==null||!MessageDigest.isEqual(id,pending))return false;
            pending=null;
            accepted++;
            return true;
        }
    }
    private static void lockCase(String scenario,SSLSocket socket,DataInputStream in,OutputStream out,byte[] ack,
                                 Reservation slot)throws Exception{
        byte[] locked={15,0,0,0,0};
        byte[] wake=new byte[21];wake[0]=16;wake[4]=16;
        for(int j=0;j<16;j++)wake[j+5]=(byte)(j*17);
        check(in.readUnsignedByte()==0x81&&in.readInt()==7&&in.readNBytes(7).length==7);
        check(in.readUnsignedByte()==0x82&&in.readInt()==10&&in.readNBytes(10).length==10);
        // Before the render ACK, the first reply must still be a plain echo.
        ping(out,1);control(in,new byte[]{0,0,0,0,0,0,0,1});
        if(scenario.equals("early")){
            out.write(locked);
        }else if(scenario.equals("wakeEarly")){
            out.write(wake);
        }else{
            out.write(ack);out.flush();
            for(String capability:new String[]{"PSQOS001","PSVQ0001","PSAUD001"})
                control(in,capability.getBytes("US-ASCII"));
            if(scenario.equals("legacy")){
                // A v1 receiver discards unknown 8-byte PONGs and keeps streaming.
                for(int j=0;j<2;j++){
                    check(in.readUnsignedByte()==0x85&&in.readInt()==8);
                    in.readLong();
                }
                ping(out,2);control(in,new byte[]{0,0,0,0,0,0,0,2});
                check(in.readUnsignedByte()==0x82&&in.readInt()==10&&in.readNBytes(10).length==10);
                return;
            }
            boolean resume=scenario.equals("wakeStart")||scenario.equals("resume");
            if(resume || scenario.equals("screenOff") || scenario.equals("pauseBeforeLock")){
                int kind=in.readUnsignedByte(),n=in.readInt();
                check(n==8 && LanScreenLock.wakeAdvertised(true,socket,kind,java.nio.ByteBuffer.wrap(in.readNBytes(n))));
                kind=in.readUnsignedByte();n=in.readInt();
                check(n==8 && LanScreenLock.advertised(true,socket,kind,java.nio.ByteBuffer.wrap(in.readNBytes(n))));
                // Exercise production sender and its asynchronous output on
                // the actual TLS socket, with only the UI clock substituted.
                var timer=java.util.concurrent.Executors.newSingleThreadScheduledExecutor();
                try {
                    Runnable close=()->{try{socket.close();}catch(IOException ignored){}};
                    var sent=new java.util.concurrent.CompletableFuture<byte[]>();
                    LanScreenLock.Timer later=(r,ms)->timer.schedule(r,ms,java.util.concurrent.TimeUnit.MILLISECONDS);
                    LanScreenLock notice=resume?
                        new LanScreenLock(socket,new DataOutputStream(out),new Object(),later,close,sent::complete):
                        new LanScreenLock(socket,new DataOutputStream(out),new Object(),later,close);
                    notice.pause(scenario.equals("screenOff")||scenario.equals("wakeStart"),()->true);
                    try{check(in.read()==-1);}catch(SocketException|SSLException closed){}
                    notice.readerEnded();
                    if(resume){
                        check(slot.pending==null);
                        slot.pending=sent.get(1,java.util.concurrent.TimeUnit.SECONDS);
                        check(slot.pending.length==16 && !Arrays.equals(slot.pending,new byte[16]));
                    }
                }finally{timer.shutdownNow();}
                return;
            }
            lockCapability(in);
            switch(scenario){
                case "lock":
                    out.write(locked,0,2);out.flush();
                    Thread.sleep(15);
                    out.write(locked,2,3);
                    break;
                case "duplicate":
                    out.write(new byte[]{15,0,0,0,0,15,0,0,0,0});
                    break;
                case "lockThenEOF":out.write(locked);out.flush();return;
                case "lost":return;
                case "truncated":out.write(locked,0,4);out.flush();return;
                case "malformed":out.write(new byte[]{15,0,0,0,1,0});break;
                case "resumeFast":out.write(locked);break;
                case "wakeZero":Arrays.fill(wake,5,21,(byte)0);out.write(wake);break;
                case "wakeShort":wake[4]=15;out.write(wake,0,20);break;
                case "wakeLong":wake[4]=17;out.write(Arrays.copyOf(wake,22));break;
                case "wakeTruncated":out.write(wake,0,20);out.flush();return;
                case "wakeSplit":
                    check(LanProtocol.resumeService(Arrays.copyOfRange(wake,5,21))
                          .equals("padside-resume-00112233445566778899aabbccddeeff"));
                    out.write(wake,0,11);out.flush();Thread.sleep(10);
                    out.write(wake,11,10);
                    break;
                case "wakeReverse":
                case "reverse":ping(out,3);break;
                default:throw new AssertionError(scenario);
            }
        }
        out.flush();
        // Neither a valid lock nor a rejected packet needs a tablet-side close.
        try{check(in.read()==-1);}catch(SocketException|SSLException closed){}
    }
    private static void desktop(DataInputStream in,OutputStream out,byte[] ack)throws Exception{
        byte[] enabled={'P','S','G','1',0,63,0,0};
        control(in,enabled);
        // A valid PSG1 alone cannot grant control before first render.
        gesture(out,3);ping(out,1);
        check(in.readUnsignedByte()==0x81&&in.readInt()==7&&in.readNBytes(7).length==7);
        check(in.readUnsignedByte()==0x82&&in.readInt()==10&&in.readNBytes(10).length==10);
        button(out,16);
        out.write(ack);out.flush();
        for(String capability:new String[]{"PSQOS001","PSVQ0001","PSAUD001"})
            control(in,capability.getBytes("US-ASCII"));
        lockCapability(in);
        notice(in,0,0,0);
        gesture(out,3);notice(in,0,1,14);
        Thread.sleep(560);
        button(out,15);notice(in,0,8,15);
        Thread.sleep(560);
        gesture(out,1);
        // No host ACK yet. Neither the tap nor the extra command may
        // escape to the renderer. A private reply is triggered by ping 2.
        out.write(new byte[]{3,0,0,0,7,0,30,1,1,2,3,4});
        gesture(out,4);notice(in,0,6,15);
        ping(out,2);notice(in,1,1,16);
        Thread.sleep(560);
        gesture(out,4);notice(in,1,4,15);
        button(out,14);notice(in,1,4,14);
        button(out,16);ping(out,3);notice(in,1,7,16);
        Thread.sleep(560);
        gesture(out,1);ping(out,4);notice(in,0,1,16);
        Thread.sleep(560);
        gesture(out,4);notice(in,0,2,15);
        ping(out,5);control(in,new byte[]{'P','S','G','1',0,0,0,0});
        button(out,14);ping(out,6);
        control(in,enabled);notice(in,0,0,0);
        // A private host event with no outstanding switch is consumed.
        ping(out,7);control(in,new byte[]{0,0,0,0,0,0,0,7});
    }
    public static void main(String[] args)throws Exception {
        CertAndKeyGen keys = new CertAndKeyGen("EC","SHA256withECDSA");
        keys.generate(256);
        var cert = keys.getSelfCertificate(new X500Name("CN=ClientFixture"), 600);
        var store = KeyStore.getInstance("PKCS12");
        store.load(null,null);
        store.setKeyEntry("test",keys.getPrivateKey(),new char[0],new java.security.cert.Certificate[]{cert});
        var km = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        km.init(store,new char[0]);
        var context = SSLContext.getInstance("TLSv1.3");
        context.init(km.getKeyManagers(),new TrustManager[0],null);
        InetAddress loop = InetAddress.getByAddress(new byte[]{127,0,0,1});
        try (var server = (SSLServerSocket) context.getServerSocketFactory().createServerSocket(0,1,loop)) {
            server.setEnabledProtocols(new String[]{"TLSv1.3"});
            server.setSoTimeout(6000);
            byte[] signedPoint=System.in.readNBytes(65);
            var publicPoint = LanProtocol.publicKey(signedPoint);
            byte[] hint = MessageDigest.getInstance("SHA-256").digest(signedPoint);
            var response = new DataOutputStream(System.out);
            response.writeShort(server.getLocalPort());
            response.write(MessageDigest.getInstance("SHA-256").digest(cert.getEncoded()));
            response.flush();
            boolean onlyDesktop=args.length==1&&args[0].equals("--desktop");
            boolean onlyLock=args.length>0&&args[0].equals("--lock");
            int firstCase=onlyDesktop||onlyLock?1:0;
            Reservation slot=new Reservation();
            for (int i=onlyDesktop?11:onlyLock?12:0;i<12+args.length-firstCase;i++) {
                try (var socket=(SSLSocket)server.accept()) {
                    socket.setSoTimeout(4000);
                    if (i==0) {
                        try { socket.startHandshake(); check(socket.getInputStream().read()<0); }
                        catch (IOException expected) {}
                        continue;
                    }
                    socket.startHandshake();
                    check(socket.getSession().getProtocol().equals("TLSv1.3"));
                    var in = new DataInputStream(socket.getInputStream());
                    var out = socket.getOutputStream();
                    if (i==10) {
                        // Simulate the Mac cancelling while its keychain UI is
                        // pending. A late signature must never reach the tablet.
                        var challenge=new byte[36];
                        new SecureRandom().nextBytes(challenge);
                        System.arraycopy(new byte[]{'P','S','W','1'},0,challenge,0,4);
                        out.write(challenge);out.flush();
                        try {
                            int first=in.read();
                            if(first!=-1){
                                check(first==0 && in.read()==0);
                                byte[] header=in.readNBytes(32);
                                if(header.length==32)check(Arrays.equals(header,hint));
                                check(in.read()==-1);
                            }
                        }catch(SocketException|SSLException closed){}
                        continue;
                    }
                    String scenario=i>=12?args[firstCase+i-12]:"";
                    boolean refused=Arrays.asList("wrongID","replay","oldGate","usedID").contains(scenario);
                    boolean resume=refused||scenario.equals("resume")||scenario.equals("resumeFast");
                    boolean fast=i==6||scenario.equals("resumeFast");
                    int[] changes={0};
                    LanProtocol.ApprovalWindow window=waiting->{
                        check(waiting==(changes[0]==0));
                        changes[0]++;
                        socket.setSoTimeout(waiting ? 9000 : 2200);
                    };
                    LanProtocol.VideoGate ordinary=()->{check(!resume);return true;};
                    int calls=slot.calls,accepted=slot.accepted,command;
                    boolean old=scenario.equals("oldGate");
                    try{
                        command=old ? LanProtocol.authorize(publicPoint,in,out,ordinary,hint,window):
                            LanProtocol.authorize(publicPoint,in,out,ordinary,hint,window,slot);
                    }catch(IOException rejected){
                        if(!refused)throw rejected;
                        check(changes[0]==2 && slot.calls==calls+(old?0:1) && slot.accepted==accepted);
                        continue;
                    }
                    check(!refused && changes[0]==2 && slot.calls==calls+(resume?1:0) &&
                        slot.accepted==accepted+(resume?1:0));
                    if (i==1) { check(command==LanProtocol.PING); continue; }
                    check(command==(resume?(fast?0x59:0x58):(fast?LanProtocol.VIDEO_FAST:LanProtocol.VIDEO)));
                    byte[] hello={1,0,0,0,10,0,1,11,64,7,8,1,53,60,2};
                    if(fast){hello[13]=(byte)144;hello[14]=(byte)0x82;}
                    out.write(hello,0,3);
                    out.flush();
                    Thread.sleep(30);
                    out.write(hello,3,12);
                    byte[] ack = {6,0,0,0,0};
                    if(i==11){desktop(in,out,ack);continue;}
                    if(i>=12){lockCase(scenario,socket,in,out,ack,slot);continue;}
                    if (i==3) { // ACK before any frame
                        out.write(ack); out.flush();
                        try { check(in.read()<0); } catch(SocketException expected) {}
                        continue;
                    }
                    out.write(new byte[]{3,0,0,0,7,4,91,2,1,2,3,4});
                    out.flush();
                    check(in.readUnsignedByte()==0x81 && in.readInt()==7);
                    check(Arrays.equals(in.readNBytes(7),new byte[]{2,11,64,7,8,0,1}));
                    check(in.readUnsignedByte()==0x82 && in.readInt()==262144);
                    byte[] frame = in.readNBytes(262144);
                    check(frame.length==262144 && frame[0]==1 && frame[262143]==99);
                    if(i==4)continue; // First frame sent, disconnected before rendering.
                    if(i==5){ // Keep both directions healthy, withhold the display notification.
                        for(int n=0; n<17; n++){
                            try{
                                out.write(new byte[]{5,0,0,0,8,0,1,2,3,4,5,6,7});
                                out.flush();
                                check(in.readUnsignedByte()==0x85 && in.readInt()==8 && in.readLong()==0x0001020304050607L);
                            }catch(IOException closed){break;}
                            Thread.sleep(550);
                        }
                        continue;
                    }
                    out.write(ack,0,2);
                    out.flush();
                    Thread.sleep(10);
                    out.write(ack,2,3);
                    out.flush();
                    if(i!=8&&i!=9)lockCapability(in);
                    if(i==8){
                        check(in.readUnsignedByte()==0x85 && in.readInt()==8);
                        check(Arrays.equals(in.readNBytes(8),"PSIME001".getBytes(java.nio.charset.StandardCharsets.US_ASCII)));
                        check(in.readUnsignedByte()==0x85 && in.readInt()==8);
                        check(Arrays.equals(in.readNBytes(8),"PSQOS001".getBytes(java.nio.charset.StandardCharsets.US_ASCII)));
                        lockCapability(in);
                        for(byte[] report:new byte[][]{{24,0},{24,0},{24,1},{24,2},{50,0}}){
                            out.write(new byte[]{10,0,0,0,2});out.write(report);
                        }
                        byte[] ask={7,0,0,0,8,0,0,0,11,1,2,3,4};
                        out.write(ask); // No preceding finger gesture. Must be ignored.
                        out.write(new byte[]{3,0,0,0,7,0,30,1,1,2,3,4});
                        out.write(new byte[]{3,0,0,0,7,2,36,1,1,2,3,4});
                        ask[8]=12;
                        out.write(ask);out.flush();
                        check(in.readUnsignedByte()==0x87 && in.readInt()==5 && in.readInt()==12 && in.read()==1);
                        byte[] text="你好".getBytes(java.nio.charset.StandardCharsets.UTF_8);
                        for(int j=0;j<2;j++){
                            out.write(new byte[]{8,0,0,0,10,0,0,0,12});
                            out.write(text);out.flush();
                        }
                        check(in.readUnsignedByte()==0x87 && in.readInt()==5 && in.readInt()==12 && in.read()==2);
                    }
                    if(i==9){
                        check(in.readUnsignedByte()==0x85 && in.readInt()==8);
                        check(Arrays.equals(in.readNBytes(8),"PSIME001".getBytes(java.nio.charset.StandardCharsets.US_ASCII)));
                        check(in.readUnsignedByte()==0x85 && in.readInt()==8);
                        check(Arrays.equals(in.readNBytes(8),LanAudio.VIDEO_CREDIT));
                        out.write(LanAudio.videoReceipt(0));out.flush();
                        check(in.readUnsignedByte()==0x85 && in.readInt()==8);
                        check(Arrays.equals(in.readNBytes(8),"PSAUD001".getBytes(java.nio.charset.StandardCharsets.US_ASCII)));
                        lockCapability(in);
                        out.write(LanAudio.ack(0,0,LanAudio.CAPABLE));out.flush();
                        check(in.readUnsignedByte()==LanAudio.OPEN && in.readInt()==4 && in.readInt()==42);
                        out.write(LanAudio.ack(42,0,LanAudio.READY));out.flush();
                        for(int seq=1;seq<=25;seq++){
                            check(in.readUnsignedByte()==LanAudio.DATA && in.readInt()==1928 && in.readInt()==42 && in.readInt()==seq);
                            byte[] samples=in.readNBytes(AudioFrames.BYTES);check(samples.length==AudioFrames.BYTES);
                            for(byte sample:samples)check(sample==(seq==1?0:seq));
                            out.write(LanAudio.ack(42,seq,LanAudio.ACCEPTED));out.flush();
                        }
                        check(in.readUnsignedByte()==LanAudio.STOP && in.readInt()==4 && in.readInt()==42);
                        out.write(LanAudio.ack(42,0,LanAudio.STOPPED));out.flush();
                        for(int n=0;n<=5;n++){
                            byte y=n==0?(byte)3:(byte)0x88;
                            out.write(new byte[]{3,0,0,0,7,0,30,1,1,2,y,4});
                            out.write(new byte[]{3,0,0,0,7,2,36,1,1,2,y,4});
                            out.write(new byte[]{7,0,0,0,8,0,0,0,(byte)(n+1),1,2,y,4});
                            out.flush();
                            check(in.readUnsignedByte()==0x87 && in.readInt()==5 && in.readInt()==n+1 && in.read()==0);
                        }
                        // Reject stray receiver text while the Mac owns the draft.
                        out.write(new byte[]{8,0,0,0,5,0,0,0,1,65});out.flush();
                        Thread.sleep(3700); // packet gap that should not end the stream
                    }
                    out.write(new byte[]{5,0,0,0,8,0,1,2,3,4,5,6,7});
                    out.flush();
                    check(in.readUnsignedByte()==0x85 && in.readInt()==8 && in.readLong()==0x0001020304050607L);
                    if(i==7){ // authenticated and acknowledged, then silently lose all packets
                        socket.setSoTimeout(8600);
                        try{check(in.read()==-1);}catch(SocketException|SSLException closed){}
                    }
                    if(i==6){ // A second render notification on the same connection is invalid.
                        out.write(ack); out.flush();
                        try { check(in.read()<0); } catch(SocketException expected) {}
                    }
                }
            }
        }
    }
}
