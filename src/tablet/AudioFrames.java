package local.padside.touch;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

/** The USB stream has exactly one outstanding PCM block in Java. */
final class AudioFrames {
    static final int RATE=48000, SAMPLES=RATE/100, ALIGN=4, BYTES=SAMPLES*ALIGN;
    private static final byte[] READY={0x52}, ACCEPTED={0x4b};
    static final int STALL_MS=450, STEADY_FRAMES=SAMPLES*3;
    static final int WARMUP_MS=850, FIRST_WRITE_MS=115, WARM_WRITE_MS=45, WRITE_MS=100;
    private AudioFrames(){}

    // The playback head is an unsigned, wrapping sample counter. A successful
    // write alone does not mean the output is actually consuming samples.
    static final class Progress {
        private int last;
        private long changed=-1;
        boolean moving(long now,int head){
            if(changed<0 || head!=last){changed=now;last=head;}
            return now>=changed && now-changed<STALL_MS;
        }
    }

    // Shrinking a live AudioTrack does not discard silence already in its
    // larger startup queue. Demand progress *after* shrinking as well as
    // several timely, complete writes before telling the Mac it can switch.
    static final class Warmup {
        private int head, writes, advances;
        Warmup(int initialHead){head=initialHead;}
        boolean accepted(long elapsedMs,int position){
            if(elapsedMs<0 || elapsedMs>=WARM_WRITE_MS){
                writes=0;
                advances=0;
            }else{
                ++writes;
                if(position!=head)++advances;
            }
            head=position;
            return writes>=3 && advances>=2;
        }
    }

    static boolean accepts(String id,int port,int activePort){
        return port>1024 && port<=65535 && port==activePort && id!=null &&
            id.length()==32 && id.matches("[0-9a-f]{32}");
    }

    interface Sink {
        void activate() throws IOException;
        void enqueue(byte[] block) throws IOException;
    }

    static void pump(String id,InputStream in,OutputStream out,Sink sink) throws IOException {
        DataInputStream input=new DataInputStream(in);
        out.write(("PA01"+id).getBytes(StandardCharsets.US_ASCII));
        if(input.read()!=0x41)throw new IOException();
        sink.activate();
        out.write(READY);
        byte[] block=new byte[BYTES];
        for(;;){
            input.readFully(block);
            sink.enqueue(block);
            out.write(ACCEPTED);
        }
    }
}
