package local.padside.touch;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;

/** PCM and its acknowledgments are carried only in the active paired link.
 * A slow speaker cannot block the video decoder or grow an unbounded queue. */
final class LanAudio {
    static final byte[] CAPABILITY="PSAUD001".getBytes(StandardCharsets.US_ASCII);
    static final byte[] VIDEO_CREDIT="PSVQ0001".getBytes(StandardCharsets.US_ASCII);
    static byte[] videoReceipt(int delivered){
        return ByteBuffer.allocate(9).put((byte)14).putInt(4).putInt(delivered).array();
    }
    static final int OPEN=0x89, DATA=0x8a, STOP=0x8b;
    static final int CAPABLE=0, READY=1, ACCEPTED=2, STOPPED=3, FAILED=4;
    static final int WINDOW=7;
    static final class Block {
        final int serial;
        final byte[] bytes=new byte[AudioFrames.BYTES];
        final long queued;
        Block(int n,ByteBuffer payload,long time){serial=n;payload.get(bytes);queued=time;}
    }
    private final ArrayBlockingQueue<Block> queue=new ArrayBlockingQueue<>(WINDOW);
    private int serial;
    final int id;
    LanAudio(int ticket){id=ticket;}
    boolean offer(ByteBuffer data,long when){
        if(data.remaining()!=4+AudioFrames.BYTES)return false;
        int next=data.getInt();
        if(next==0||next!=serial+1||!queue.offer(new Block(next,data,when)))return false;
        serial=next;
        return true;
    }
    Block next(long ms)throws InterruptedException{return queue.poll(ms,TimeUnit.MILLISECONDS);}
    void clear(){queue.clear();}
    static byte[] ack(int id,int serial,int code){
        return ByteBuffer.allocate(14).put((byte)12).putInt(9).putInt(id).putInt(serial).put((byte)code).array();
    }
}
