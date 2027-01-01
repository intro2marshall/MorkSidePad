package local.padside.touch;

import java.util.Arrays;

// Only the display SurfaceView can provide contacts. No mouse, tablet pen or
// keyboard collections. This class is also compiled on the host for replay tests.
final class ContactFrame {
    static final int SLOTS=5, SIZE=SLOTS*6+1, INPUT=33;
    static final int DOWN=7, UP=4, CANCEL=15;
    final int[] owner=new int[SLOTS], id=new int[SLOTS], x=new int[SLOTS], y=new int[SLOTS];
    final boolean[] keep=new boolean[SLOTS];
    int live;
    ContactFrame(){Arrays.fill(owner,-1);}
    interface Sender { boolean send(byte[] data); }
    static int scale(float v,int length){
        if(!Float.isFinite(v)||length<=0||v<0||v>length)throw new IllegalArgumentException("axis");
        return Math.min(32767,Math.round(v*(32767f/length)));
    }
    static boolean inTestArea(int x,int y){
        return x>=10814 && x<=21953 && y>=10486 && y<=22281;
    }
    static void pair(byte[] b,int index,int v){b[index]=(byte)v;b[index+1]=(byte)(v>>8);}
    // Stable digitizer identity follows the Android ID, not the pointer index.
    // Collections must not move when an earlier finger lifts. Slot zero
    // corresponds to Contact ID 1. Inactive slots have an all-zero payload.
    int find(int key){for(int s=0;s<SLOTS;s++)if(owner[s]==key)return s;return -1;}
    static void place(byte[] b,int n,int flags,int identifier,int xx,int yy){
        int o=n*6;b[o]=(byte)flags;b[o+1]=(byte)identifier;pair(b,o+2,xx);pair(b,o+4,yy);
    }
    static byte[] empty(){return new byte[SIZE];}
    byte[] report(int flags,boolean lift){
        byte[] b=empty();int n=0;
        for(int s=0;s<SLOTS;s++)if(owner[s]>=0)
            {place(b,s,lift&&!keep[s]?UP:flags,id[s],x[s],y[s]);n++;}
        b[SIZE-1]=(byte)n;return b;
    }
    void reset(){Arrays.fill(owner,-1);live=0;}
    boolean cancel(Sender sender){
        if(live==0)return true;
        boolean ok=sender.send(report(CANCEL,false));
        ok=sender.send(report(UP,false))&&ok;
        reset();return sender.send(empty())&&ok;
    }
    // A snapshot contains all still-down contacts; a departing finger may
    // provide one last absolute position in beforeLift(). Gaps are cancelled.
    void beforeLift(int key,int xx,int yy){
        int s=find(key);if(s>=0&&xx>=0&&xx<=32767&&yy>=0&&yy<=32767){x[s]=xx;y[s]=yy;}
    }
    boolean snapshot(int n,int[] keys,int[] xx,int[] yy,Sender sender){
        if(n<0||n>SLOTS||n>keys.length||n>xx.length||n>yy.length){cancel(sender);return false;}
        int seen=0,remaining=0;
        Arrays.fill(keep,false);
        for(int i=0;i<n;i++){
            int k=keys[i];
            if(k<0||k>31||(seen&(1<<k))!=0||xx[i]<0||xx[i]>32767||yy[i]<0||yy[i]>32767){
                cancel(sender);return false;
            }
            seen|=1<<k;
            int s=find(k);
            if(s>=0){keep[s]=true;x[s]=xx[i];y[s]=yy[i];remaining++;}
        }
        if(remaining<live){
            if(!sender.send(report(DOWN,true))){cancel(sender);return false;}
            for(int s=0;s<SLOTS;s++)if(!keep[s])owner[s]=-1;
            live=remaining;
            if(n==0)return sender.send(empty());
            if(remaining==n)return true;
        }
        for(int i=0;i<n;i++)if(find(keys[i])<0){
            int s=find(-1);
            if(s<0){cancel(sender);return false;}
            id[s]=s+1;owner[s]=keys[i];x[s]=xx[i];y[s]=yy[i];live++;
        }
        if(n==0)return true;
        if(!sender.send(report(DOWN,false))){cancel(sender);return false;}
        return true;
    }
}
