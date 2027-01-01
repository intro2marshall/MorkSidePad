package local.padside.touch;

import java.nio.ByteBuffer;

/**
 * One instance per configured decoder. Codec timestamps are used even when the
 * platform batches several callbacks onto the same main-thread turn.
 * A missing callback is an unconfirmed output, not proof of a display drop.
 */
final class FrameTelemetry {
    private static final int CAPACITY=512;
    private static final long MS=1_000_000L;
    private final long[] submitted=new long[CAPACITY];
    private int read, count;
    private final long[] edges=new long[128];
    private final boolean[] transitions=new boolean[128];
    private int first, size;
    private long start,last;
    private boolean down,latest;
    private long touchNanos;
    private int frames, missed, whileDown;

    synchronized void released(long pts) {
        if (count==CAPACITY) {
            // Broken/absent notifications: stop attributing stale frames as drops.
            count=0;
            read=0;
        }
        submitted[(read+count)%CAPACITY]=pts;
        count++;
    }

    // No touch coordinates, keys or images ever leave this counter.
    synchronized void touch(boolean active,long time) {
        if (active==latest) return;
        latest=active;
        if (size==edges.length) {
            first=size=0;
            start=last=0;
            clear();
        }
        int write=(first+size)%edges.length;
        long previous=size==0?last:edges[(write+edges.length-1)%edges.length];
        edges[write]=Math.max(previous,time);
        transitions[write]=active;
        size++;
    }

    private void clear() { touchNanos=0;frames=missed=whileDown=0; }

    synchronized Window rendered(long pts,long at) {
        if (pts==Long.MAX_VALUE || at<=0 || at<last) return null;
        int skipped=0;
        for (int i=0;i<count;i++) {
            if (submitted[(read+i)%CAPACITY]!=pts) continue;
            skipped=i;
            read=(read+i+1)%CAPACITY;
            count-=i+1;
            break;
        }
        long from=last;
        while (size>0 && edges[first]<=at) {
            if (down) touchNanos+=edges[first]-from;
            from=edges[first];
            down=transitions[first];
            first=(first+1)%edges.length;
            size--;
        }
        if (down) touchNanos+=at-from;
        last=at;
        if (start==0 || at-start>5000*MS) {
            start=at;
            clear();
            return null;
        }
        frames++;
        if (down) whileDown++;
        missed+=skipped;
        if (at-start<2000*MS) return null;
        int elapsed=(int)((at-start)/MS);
        int active=(int)Math.min(elapsed, Math.max(0,(touchNanos+MS/2)/MS));
        Window result=new Window(elapsed,frames,missed,active,active==0?0:whileDown);
        start=at;
        clear();
        return result;
    }

    static final class Window {
        final int duration, rendered, dropped, touched, touchFrames;
        Window(int duration,int rendered,int dropped,int touched,int touchFrames) {
            this.duration=duration;this.rendered=rendered;this.dropped=dropped;
            this.touched=touched;this.touchFrames=touchFrames;
        }
        byte[] packet() {
            return ByteBuffer.allocate(15).put((byte)0x0B).putInt(10)
                .putShort((short)duration).putShort((short)Math.min(rendered,65535))
                .putShort((short)Math.min(dropped,65535)).putShort((short)touched)
                .putShort((short)Math.min(touchFrames,65535)).array();
        }
        int fps() { return Math.round(rendered*1000f/duration); }
        // Only judge sustained moving content. Static desktops are not failures.
        boolean overloaded(int requested) {
            return requested>60 && (rendered+dropped)*1000L>=duration*requested*.82 &&
                dropped*5>rendered+dropped && fps()<requested*.75;
        }
    }
}
