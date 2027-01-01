package local.padside.touch;

import java.io.DataOutputStream;
import java.util.concurrent.BlockingDeque;

/** One writer per transport. Never forward queued input to a replacement display. */
final class Outbound {
    final DataOutputStream target;
    final byte[] bytes;
    Outbound(DataOutputStream writer,byte[] data){target=writer;bytes=data;}

    private static boolean oneFingerMove(byte[] data) {
        return data.length==12&&data[0]==3&&data[1]==0&&data[2]==0&&data[3]==0&&data[4]==7&&
            data[7]==1&&(data[5]==1||data[5]==ScrollGate.MOVE);
    }

    boolean submit(BlockingDeque<Outbound> queue) {
        // USB relays can stall too. Replace only the tail of a contiguous
        // same-writer drag or scroll. Preserve edges, text and multi-touch.
        if(queue.size()>=24&&oneFingerMove(bytes)) {
            Outbound prior=queue.peekLast();
            if(prior!=null&&prior.target==target&&oneFingerMove(prior.bytes)&&prior.bytes[5]==bytes[5])
                queue.removeLastOccurrence(prior);
        }
        return queue.offer(this);
    }
}
