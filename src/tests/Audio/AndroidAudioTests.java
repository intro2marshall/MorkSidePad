package local.padside.touch;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.nio.ByteBuffer;

/** JVM-only USB framing tests. No Android services, files, sockets or playback. */
public final class AndroidAudioTests {
    private static final String FAKE=String.format("%032x",42);
    private static int checks;
    private static void expect(boolean ok){
        if(!ok)throw new AssertionError("Protocol invariant "+checks);
        ++checks;
    }

    private static void wireless()throws Exception{
        LanAudio feed=new LanAudio(17);
        expect(Arrays.equals(LanAudio.ack(17,4,LanAudio.ACCEPTED),new byte[]{12,0,0,0,9,0,0,0,17,0,0,0,4,2}));
        expect(!feed.offer(ByteBuffer.allocate(4).putInt(1).flip(),0));
        byte[] test=new byte[4+AudioFrames.BYTES];
        for(int n=1;n<=LanAudio.WINDOW;n++){
            test[3]=(byte)n;test[4]=(byte)n;
            expect(feed.offer(ByteBuffer.wrap(test),23+n));
            expect(!feed.offer(ByteBuffer.wrap(test),30));
        }
        test[3]=(byte)(LanAudio.WINDOW+1);
        expect(!feed.offer(ByteBuffer.wrap(test),30));
        for(int n=1;n<=LanAudio.WINDOW;n++){
            LanAudio.Block b=feed.next(1);
            expect(b.serial==n&&b.bytes[0]==n&&b.queued==23+n);
        }
        expect(feed.next(1)==null);
        expect(feed.offer(ByteBuffer.wrap(test),40));
        feed.clear();expect(feed.next(1)==null);
        System.out.println("PASS Android Wi-Fi PCM copy, ordering, bounded queue, reset and ACK layout");
    }
    private static void warmup() {
        int sample=AudioFrames.SAMPLES, steady=AudioFrames.STEADY_FRAMES;
        expect(sample==480 && steady==1440);
        expect(AudioFrames.WARM_WRITE_MS==45 && AudioFrames.FIRST_WRITE_MS>100 &&
               AudioFrames.FIRST_WRITE_MS<180 && AudioFrames.WARMUP_MS<1200);
        // One measured 48.89 ms scheduling pause previously killed the route.
        expect(AudioFrames.WRITE_MS>49 && AudioFrames.WRITE_MS<=AudioFrames.FIRST_WRITE_MS);
        expect(AudioFrames.WRITE_MS<AudioFrames.STALL_MS && AudioFrames.STEADY_FRAMES==1440);
        for(int backlog:new int[]{0,480,1440,1920,3844,4800}) {
            // Model a 100 ms cold start followed by the actual 48 kHz drain.
            // A full 3844-frame queue cannot fit the next 480-frame block
            // until after the old 45 ms first-write timeout.
            AudioFrames.Warmup gate=new AudioFrames.Warmup(0);
            int head=0,queued=backlog,elapsed=100,writes=0;
            boolean ready=false;
            while(!ready && elapsed<AudioFrames.WARMUP_MS){
                int advance=Math.max(0,queued+sample-steady);
                int ms=(advance+47)/48;
                if(backlog>=3844 && writes==0)expect(ms>AudioFrames.WARM_WRITE_MS);
                head+=advance;
                queued+=sample-advance;
                elapsed+=ms;
                ++writes;
                ready=gate.accepted(ms,head);
                if(writes<=2 || ms>=AudioFrames.WARM_WRITE_MS)expect(!ready);
            }
            expect(ready && elapsed<AudioFrames.WARMUP_MS && queued<=steady);
            expect(Math.max(0,queued+sample-steady)/48<AudioFrames.WARM_WRITE_MS);
        }
        AudioFrames.Warmup stalled=new AudioFrames.Warmup(10);
        for(int i=0;i<100;i++)expect(!stalled.accepted(1,10));
        expect(!stalled.accepted(1,20));
        expect(!stalled.accepted(80,30));
        expect(!stalled.accepted(13,40));
        expect(!stalled.accepted(9,50));
        expect(stalled.accepted(10,60));
        System.out.println("PASS cold start, 3844-frame backlog, post-shrink progress and steady write budget");
    }

    private static void simulate(int admission,int size,int fragment,boolean denyFocus,int failBlock)
        throws Exception {
        final byte[] wire=new byte[admission<0 ? 0:size+1];
        if(wire.length>0)wire[0]=(byte)admission;
        for(int n=1;n<wire.length;n++)wire[n]=(byte)(n*23+71);
        ByteArrayInputStream source=new ByteArrayInputStream(wire){
            @Override public synchronized int read(byte[] b,int offset,int limit){
                return super.read(b,offset,Math.min(limit,fragment));
            }
        };
        ByteArrayOutputStream response=new ByteArrayOutputStream();
        class Probe implements AudioFrames.Sink {
            int activations,blocks;
            byte[] first;
            @Override public void activate()throws IOException{
                expect(response.size()==36);
                ++activations;
                if(denyFocus)throw new IOException();
            }
            @Override public void enqueue(byte[] data)throws IOException{
                expect(activations==1 && data.length==1920 && response.size()==37+blocks);
                if(first==null)first=data;
                expect(first==data);
                int start=1+blocks*data.length;
                expect(Arrays.equals(data,Arrays.copyOfRange(wire,start,start+data.length)));
                if(blocks==failBlock)throw new IOException();
                ++blocks;
            }
        }
        Probe probe=new Probe();
        try{
            AudioFrames.pump(FAKE,source,response,probe);
            throw new AssertionError("End of stream must terminate the loop");
        }catch(IOException expected){}
        byte[] reply=response.toByteArray();
        expect(Arrays.equals(Arrays.copyOf(reply,36),("PA01"+FAKE).getBytes(StandardCharsets.US_ASCII)));
        boolean admitted=admission==0x41;
        expect(probe.activations==(admitted ? 1:0));
        if(!admitted || denyFocus){
            expect(reply.length==36 && probe.blocks==0 && source.available()==size);
            return;
        }
        int count=size/1920;
        if(failBlock>=0)count=Math.min(count,failBlock);
        expect(reply.length==37+count && reply[36]==0x52 && probe.blocks==count);
        for(int n=37;n<reply.length;n++)expect(reply[n]==0x4b);
    }

    public static void main(String[] args)throws Exception {
        wireless();warmup();
        expect(Arrays.equals(LanAudio.videoReceipt(0),new byte[]{14,0,0,0,4,0,0,0,0}));
        expect(Arrays.equals(LanAudio.videoReceipt(0x01020304),new byte[]{14,0,0,0,4,1,2,3,4}));
        expect(Arrays.equals(LanAudio.VIDEO_CREDIT,"PSVQ0001".getBytes(StandardCharsets.US_ASCII)));
        expect(AudioFrames.RATE==48000 && AudioFrames.SAMPLES==480 && AudioFrames.BYTES==1920);
        expect(AudioFrames.accepts(FAKE,1025,1025));
        expect(AudioFrames.accepts(FAKE,65535,65535));
        expect(!AudioFrames.accepts(FAKE,65536,65536));
        expect(!AudioFrames.accepts(FAKE,1024,1024));
        expect(!AudioFrames.accepts(FAKE,2345,2346));
        for(String invalid:new String[]{null,"",FAKE.substring(1),FAKE+"a",FAKE.toUpperCase(),
                    FAKE.substring(1)+"g",FAKE.substring(1)+"\n",FAKE.substring(1)+"０"})
            expect(!AudioFrames.accepts(invalid,2345,2345));
        AudioFrames.Progress head=new AudioFrames.Progress();
        expect(head.moving(0,0));
        expect(head.moving(449,0));
        expect(!head.moving(450,0));
        head=new AudioFrames.Progress();
        expect(head.moving(400,Integer.MAX_VALUE));
        expect(head.moving(820,Integer.MIN_VALUE));
        expect(head.moving(1100,-1));
        expect(head.moving(1500,0));
        expect(!head.moving(1950,0));
        simulate(-1,0,1,false,-1);
        simulate(0x42,1920,5,false,-1);
        simulate(0x41,3840,7,true,-1);
        for(int step:new int[]{1,3,777,1920,8192})
            for(int size:new int[]{0,1,1919,1920,1921,3839,3840,5767})
                simulate(0x41,size,step,false,-1);
        simulate(0x41,5760,138,false,0);
        simulate(0x41,5760,138,false,1);
        simulate(0x41,1920*500,512,false,-1);
        System.out.println("PASS Android USB audio protocol: "+checks+
            " checks, unavailable focus, truncated packets, rejected writes and one reusable PCM block.");
    }
}
