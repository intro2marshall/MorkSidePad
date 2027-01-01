package local.padside.touch;

import java.util.ArrayDeque;
import java.util.Arrays;

// BluetoothHidDevice.sendReport crosses Binder. Keep it off Android's UI
// thread. Only adjacent position samples for the very same fingers may merge.
final class ReportPump implements Runnable {
    static final int LIMIT=18;
    // 180Hz is already above this display's maximum presentation rate.
    // Leave room on Bluetooth for lift reports during unbuffered input.
    static final long MOVE_NS=5555556L,MIN_TAP_NS=18500000L;
    static int mask(byte[] b,int flags){
        int bits=0;
        for(int i=0;i<ContactFrame.SLOTS;i++)if(b[i*6]==flags)bits|=1<<i;
        return bits;
    }
    private static final class Pending {
        byte[] data;
        final boolean move;
        Pending(byte[] data,boolean move){this.data=data;this.move=move;}
    }
    private final ArrayDeque<Pending> queue=new ArrayDeque<>();
    private final ContactFrame.Sender sink;
    private final Runnable onFault,onStart;
    private final Thread thread;
    private boolean closing,failed;
    ReportPump(ContactFrame.Sender sink,Runnable onFault){
        this(sink,onFault,()->{});
    }
    ReportPump(ContactFrame.Sender sink,Runnable onFault,Runnable onStart){
        this.sink=sink;this.onFault=onFault;this.onStart=onStart;
        thread=new Thread(this,"PadSide HID");
        thread.setPriority(Thread.NORM_PRIORITY+1);
        thread.start();
    }
    static boolean sameFingers(byte[] a,byte[] b){
        if(a.length!=ContactFrame.SIZE || b.length!=a.length || a[a.length-1]!=b[b.length-1])return false;
        for(int i=0;i<ContactFrame.SIZE-1;i+=6){
            if(a[i]!=b[i] || a[i+1]!=b[i+1] || (a[i]!=ContactFrame.DOWN && a[i]!=0))return false;
        }
        return a[a.length-1]!=0;
    }
    synchronized boolean offer(byte[] data,boolean move){
        if(closing||failed||data.length!=ContactFrame.SIZE)return false;
        Pending old=queue.peekLast();
        if(move&&old!=null&&old.move&&sameFingers(old.data,data)){
            old.data=data;return true;
        }
        if(queue.size()>=LIMIT)return false;
        queue.addLast(new Pending(data,move));notifyAll();return true;
    }
    synchronized void discardMotion(){
        while(!queue.isEmpty()&&queue.getLast().move)queue.removeLast();
    }
    public void run(){
        onStart.run();
        byte[] last=ContactFrame.empty();
        long sent=0,began=0;
        int fingers=0;
        try{
            while(true){
                Pending item;
                synchronized(this){
                    while(!closing&&queue.isEmpty())wait();
                    if(queue.isEmpty())return;
                    item=queue.peekFirst();
                    long due=0;
                    if(item.move&&sameFingers(last,item.data)){
                        if(Arrays.equals(last,item.data)){queue.removeFirst();continue;}
                        // A boundary waiting behind the final move may flush
                        // that one position early. No unbounded MOVE backlog.
                        if(queue.size()==1)due=sent+MOVE_NS;
                    }else if(began!=0 && (mask(item.data,ContactFrame.UP)&fingers)!=0){
                        // A confirmation from the magnifier can start and
                        // finish within one binder transaction. Separate the
                        // two edges so macOS always sees a distinct tap.
                        due=began+MIN_TAP_NS;
                    }
                    long remain=due-System.nanoTime();
                    if(!closing&&due!=0&&remain>0&&remain<=MIN_TAP_NS){
                        wait(remain/1000000L,(int)(remain%1000000L));
                        continue;
                    }
                    queue.removeFirst();
                }
                if(!sink.send(item.data))break;
                sent=System.nanoTime();
                int active=mask(item.data,ContactFrame.DOWN);
                if((active&~fingers)!=0)began=sent;
                if(active==0)began=0;
                fingers=active;last=item.data;
            }
        }catch(InterruptedException e){Thread.currentThread().interrupt();}
        catch(RuntimeException ignored){}
        synchronized(this){failed=true;queue.clear();}
        onFault.run();
    }
    boolean finish(){
        synchronized(this){closing=true;notifyAll();}
        try{thread.join(90);}catch(InterruptedException e){Thread.currentThread().interrupt();}
        synchronized(this){
            if(thread.isAlive()){queue.clear();thread.interrupt();return false;}
            return !failed;
        }
    }
}
