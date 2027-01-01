package local.padside.touch;
import java.util.*;

public final class ContactTests {
    static final ArrayList<byte[]> sent=new ArrayList<>();
    static final ContactFrame.Sender ok=b->{sent.add(b);return true;};
    static int[][] position=new int[32][2];
    static final ContactFrame device=new ContactFrame();
    static int u16(byte[] b,int x){return (b[x]&255)+256*(b[x+1]&255);}
    static void check(boolean value){if(!value)throw new AssertionError();}
    static byte[] last(){return sent.get(sent.size()-1);}
    static void feed(int... keys){
        int[] x=new int[keys.length],y=new int[keys.length];
        for(int i=0;i<keys.length;i++){x[i]=position[keys[i]][0];y[i]=position[keys[i]][1];}
        check(device.snapshot(keys.length,keys,x,y,ok));
        check(device.live==keys.length);
        for(int k:keys){
            int index=device.find(k);check(index>=0);
            byte[] b=last();int p=index*6;
            check(b[p]==7&&b[p+1]==index+1);
            check(u16(b,p+2)==position[k][0]&&u16(b,p+4)==position[k][1]);
        }
    }
    static boolean blank(byte[] b){return Arrays.equals(b,new byte[31]);}
    public static void main(String[] args){
        check(ContactFrame.scale(1440,2880)==16384&&ContactFrame.scale(1800,1800)==32767);
        check(ContactFrame.inTestArea(16384,16384));
        check(!ContactFrame.inTestArea(32767,16384)&&!ContactFrame.inTestArea(16384,0));
        for(float v:new float[]{Float.NaN,Float.POSITIVE_INFINITY,-1f,2881}){
            try{ContactFrame.scale(v,2880);throw new AssertionError();}catch(IllegalArgumentException expected){}
        }
        for(int i=0;i<32;i++){position[i][0]=324+i*300;position[i][1]=i*1017;}
        feed(31);feed(2,31);
        check(device.find(31)==0&&device.find(2)==1);
        feed(31,2);
        device.beforeLift(31,32767,1234);feed(2);check(last()[0]==4&&u16(last(),2)==32767&&u16(last(),4)==1234);
        feed(2);check(device.find(2)==1&&last()[0]==0&&last()[1]==0&&last()[6]==7);
        feed();check(blank(last()));
        feed(0,1,2,3,4);check(last()[30]==5);
        int before=sent.size();
        feed(4,2,3,1,31);
        check(sent.size()==before+2&&sent.get(before)[0]==4&&last()[0]==7&&device.find(31)==0);
        check(device.cancel(ok));check(blank(last()));
        for(int s=0;s<5;s++)check(sent.get(sent.size()-3)[s*6]==15&&sent.get(sent.size()-2)[s*6]==4);
        feed(0,1);int[] d={0,0};
        check(!device.snapshot(2,d,d,d,ok));check(blank(last())&&device.live==0);
        feed(6);check(!device.snapshot(1,new int[]{1},new int[]{-1},d,ok));check(device.live==0);
        check(!device.snapshot(1,d,d,d,b->false));check(device.live==0);
        check(!device.snapshot(6,new int[6],new int[6],new int[6],ok));
        Random rand=new Random(613);
        int reportCount=0;
        for(int iteration=0;iteration<20000;iteration++){
            sent.clear();
            int[] old=device.owner.clone();
            int[] keys=rand.ints(0,32).distinct().limit(rand.nextInt(6)).toArray();
            for(int i:keys){position[i][0]=rand.nextInt(32768);position[i][1]=rand.nextInt(32768);}
            feed(keys);
            for(int k:keys)for(int j=0;j<5;j++)if(old[j]==k)check(device.find(k)==j);
            for(byte[] r:sent){
                check(r.length==31);int count=0;
                for(int j=0;j<5;j++)if(r[j*6]!=0){count++;check(r[j*6+1]==j+1);}
                check(r[30]==count);
            }
            reportCount+=sent.size();
        }
        feed();check(blank(last()));
        System.out.println("PASS 20,000 frames / "+reportCount+" reports; reorder, full rollover, lift, cancel, malformed, loss, test bounds");
    }
}
