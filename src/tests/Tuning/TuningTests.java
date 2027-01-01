package local.padside.touch;

import java.util.*;
import java.util.concurrent.*;

public final class TuningTests {
    static void check(boolean b){if(!b)throw new AssertionError();}
    static void layout(){
        for(int[] size:new int[][]{{2786,1742},{2880,1800},{2368,1480},{2304,1440}}){
            TouchTuning t=new TouchTuning(size[0],size[1],62,4);
            check(t.pace==0&&t.feedback&&t.menuPixels(1800)==62);
            int last=-1;
            for(int x=0;x<=2880;x++){
                int hid=t.x(x,2880);
                check(hid>=last);last=hid;
                double observed=hid/32767.0*2880*2880/size[0];
                check(Math.abs(observed-x)<.07);
            }
            last=-1;
            for(int y=0;y<=1800;y++){
                int hid=t.y(y,1800);
                check(hid>=last);last=hid;
                double observed=hid/32767.0*1800*1800/size[1];
                check(Math.abs(observed-y)<.05);
            }
        }
        for(int[] values:new int[][]{{2880,1800,30,11},{2880,1800,30,32},{0,1800,30,0},{2880,1800,30,3},{2880,1800,161,1},{2880,1600,31,0}}){
            try{new TouchTuning(values[0],values[1],values[2],values[3]);throw new AssertionError();}
            catch(IllegalArgumentException ok){}
        }
        TouchTuning saved=new TouchTuning(2786,1742,62,13);
        check(saved.remember&&saved.pace==1&&saved.feedback);
        TouchTuning t=new TouchTuning(2786,1742,62,0);
        check(!t.remember);
        for(float v:new float[]{Float.NaN,-1,2881,Float.POSITIVE_INFINITY}){
            try{t.x(v,2880);throw new AssertionError();}catch(IllegalArgumentException ok){}
        }
    }
    static void menu(){
        MenuAim a=new MenuAim();
        check(!a.start(134,62,2880,1800,62));
        check(!a.start(2277,4,2880,1800,0));
        for(int x=0;x<2880;x++){
            check(a.start(x,48,2880,1800,62));
            check(a.move(Math.min(x+9,2879),44,false)&&!a.moved()&&a.x()==x&&a.y()==31);
            check(a.move(Math.max(0,x-18),40,true)&&a.x()==x);
            a.cancel();check(!a.active());
        }
        check(a.start(2400,11,2880,1800,62));
        check(a.move(2510,36,false)&&a.moved()&&Math.abs(a.x()-2440)<.1);
        check(a.move(2525,40,true)&&Math.abs(a.x()-2440)<.1);
        check(!a.move(2480,160,false)&&!a.active());
        check(!a.start(Float.NaN,11,2880,1800,62));
    }
    static void queue()throws Exception{
        CountDownLatch began=new CountDownLatch(1),gate=new CountDownLatch(1);
        List<byte[]> packets=new ArrayList<>();
        ReportPump p=new ReportPump(b->{
            began.countDown();
            try{if(!gate.await(2,TimeUnit.SECONDS))return false;}catch(InterruptedException ex){return false;}
            packets.add(b);return true;
        },()->{throw new AssertionError();});
        int[] keys={2,3},x={100,200},y={100,300};
        ContactFrame f=new ContactFrame();
        ContactFrame.Sender boundary=b->p.offer(b,false),move=b->p.offer(b,true);
        check(f.snapshot(1,keys,x,y,boundary));check(began.await(1,TimeUnit.SECONDS));
        for(int i=1;i<2000;i++){x[0]=i;check(f.snapshot(1,keys,x,y,move));}
        check(f.snapshot(2,keys,x,y,boundary));
        for(int i=2000;i<5000;i++){x[1]=i;check(f.snapshot(2,keys,x,y,move));}
        check(f.snapshot(1,keys,x,y,boundary));
        check(f.snapshot(0,keys,x,y,boundary));
        gate.countDown();check(p.finish());
        check(packets.size()==7);
        check(packets.get(0)[0]==7&&packets.get(1)[2]==(byte)1999);
        check(packets.get(2)[6]==7&&packets.get(3)[8]==(byte)4999);
        check(packets.get(4)[6]==4&&packets.get(5)[0]==4&&Arrays.equals(packets.get(6),ContactFrame.empty()));
        check(!p.offer(ContactFrame.empty(),false));
        packets.clear();
        ReportPump again=new ReportPump(b->{packets.add(b);return true;},()->{throw new AssertionError();});
        check(f.snapshot(2,keys,x,y,b->again.offer(b,false)));
        check(f.cancel(b->again.offer(b,false)));check(again.finish());
        check(packets.size()==4&&packets.get(1)[0]==15&&packets.get(2)[0]==4&&packets.get(3)[30]==0);
        CountDownLatch fault=new CountDownLatch(1);
        ReportPump bad=new ReportPump(b->false,fault::countDown);
        check(bad.offer(ContactFrame.empty(),false));
        check(fault.await(1,TimeUnit.SECONDS)&&!bad.finish());
    }
    static void stationaryAndBurst()throws Exception{
        List<Long> times=new ArrayList<>();
        List<byte[]> reports=new ArrayList<>();
        CountDownLatch done=new CountDownLatch(1);
        ReportPump pump=new ReportPump(b->{
            times.add(System.nanoTime());reports.add(b);if(b[30]==0)done.countDown();return true;
        },()->{throw new AssertionError();});
        ContactFrame f=new ContactFrame();
        int[] k={3},x={12000},y={17000};
        check(f.snapshot(1,k,x,y,b->pump.offer(b,false)));
        for(int i=0;i<1500;i++)check(f.snapshot(1,k,x,y,b->pump.offer(b,true)));
        check(f.snapshot(0,k,x,y,b->pump.offer(b,false)));
        check(done.await(1,TimeUnit.SECONDS)&&pump.finish());
        check(reports.size()==3&&reports.get(0)[0]==7&&reports.get(1)[0]==4&&reports.get(2)[30]==0);
        check(times.get(1)-times.get(0)>=ReportPump.MIN_TAP_NS);
        times.clear();reports.clear();
        CountDownLatch end=new CountDownLatch(1);
        ReportPump stream=new ReportPump(b->{
            times.add(System.nanoTime());reports.add(b);if(b[30]==0)end.countDown();return true;
        },()->{throw new AssertionError();});
        check(f.snapshot(1,k,x,y,b->stream.offer(b,false)));
        for(int i=0;i<85;i++){
            x[0]+=10;check(f.snapshot(1,k,x,y,b->stream.offer(b,true)));Thread.sleep(1);
        }
        check(f.snapshot(0,k,x,y,b->stream.offer(b,false)));
        check(end.await(1,TimeUnit.SECONDS)&&stream.finish());
        check(reports.size()>=5&&reports.size()<65);
        for(int i=1;i<reports.size()-3;i++)check(times.get(i)-times.get(i-1)>5000000);
        int last=reports.size()-1;
        check(reports.get(last-1)[0]==4&&reports.get(last)[30]==0);
        check(((reports.get(last-2)[2]&255)+(reports.get(last-2)[3]&255)*256)==x[0]);
        System.out.println("PASS 1,500 identical moves suppressed, distinct tap edges, 85 rapid samples -> "+(last-2)+" moves, final position and lift preserved");
    }
    static void timing(){
        long ms=1000000L,now=100000*ms,pts=(now+40*ms)/1000;
        RenderClock c=new RenderClock();
        check(c.due(pts,now,0,0)==now);
        check(new RenderClock().due(pts,now,1,0)==now);
        check(new RenderClock().due(pts,now,2,0)==now+34*ms);
        check(c.due(0,now,0,0)==now&&c.due(Long.MAX_VALUE,now,0,0)==now);
        check(c.due(pts+120000,now,0,0)==now);
        long previous=0;
        c=new RenderClock();
        Random seed=new Random(1393871);
        for(int f=0;f<10000;f++){
            long base=now+f*6944444L;
            long arrival=base+(6+seed.nextInt(5))*ms;
            int mode=f<1500?0:f<2200?1:f<3300?2:0;
            long current=c.due((base+40*ms)/1000,arrival,mode,(f%700)<180?arrival+10000000:0);
            check(current>=arrival&&current<=arrival+34*ms+1&&current>previous);
            if(f>1510&&f<2200)check(current==arrival);
            if(f>2210&&f<3300)check(Math.abs(current-base-40*ms)<1000);
            previous=current;
        }
        for(long offset:new long[]{-1111111L,0L,2533333L}){
            RenderClock d=new RenderClock();
            long last=0;
            for(int f=0;f<3000;f++){
                long base=now+f*RenderClock.PERIOD;
                long when=base+(10+seed.nextInt(4))*ms;
                long epoch=base+offset+RenderClock.PERIOD*2;
                long stamp=d.due((base+40*ms)/1000,when,0,when+900*ms,epoch,RenderClock.PERIOD);
                check(stamp>=when&&stamp<=when+22*ms);
                if(f>1)check(stamp-last==RenderClock.PERIOD);
                last=stamp;
            }
        }
        RenderClock drag=new RenderClock();
        for(int i=0;i<125;i++){
            long base=now+i*16666667L,at=base+10*ms;
            long stamp=drag.due((base+40*ms)/1000,at,0,at+900*ms,base,RenderClock.PERIOD);
            if(i>=2)check(stamp==at);
        }
        now+=90000*ms;
        check(c.due((now+40*ms)/1000,now,0,now+900*ms)==now);
        // A late decode must never go back to the old +40ms reference.
        now+=20*ms;
        check(c.due((now+6*ms)/1000,now,0,now+900*ms)<=now+19*ms);
    }
    static void highRefresh(){
        TouchTuning old=new TouchTuning(2786,1742,62,13);
        TouchTuning fast=new TouchTuning(2786,1742,62,29);
        check(!old.quickScroll && fast.quickScroll&&fast.remember&&fast.feedback&&fast.pace==1);
        ScrollGate g=new ScrollGate();
        check(!g.start(2,1440,30,2880,1800,0));
        check(!g.start(2,1440,1790,2880,1800,0));
        check(!g.start(2,10,850,2880,1800,0));
        check(g.start(2,1440,900,2880,1800,5));
        check(!g.classify(2,1441,902,1800,11)&&g.waiting);
        check(g.classify(2,1442,912,1800,14)&&!g.waiting&&g.scrolling);
        g.reset();check(!g.waiting&&!g.scrolling);
        check(g.start(2,1440,900,2880,1800,5));
        check(!g.classify(2,1462,906,1800,12)&&!g.waiting&&!g.scrolling);
        check(g.start(2,1440,900,2880,1800,5));
        check(!g.classify(2,1440,927,1800,83)&&!g.waiting&&!g.scrolling);
        check(g.start(2,1440,900,2880,1800,5));
        check(!g.classify(0,1440,936,1800,14)&&!g.waiting&&!g.scrolling);
        RenderClock c=new RenderClock();
        long tick=RenderClock.PERIOD, begin=2_000_000_000L,last=0,src=85_124_000_000L;
        int single=0;
        for(int i=0;i<1440;i++){
            long here=begin+tick*i+(i%4==0?2900000:i%2==0?1650000:0);
            long when=c.wirelessDue(src+i*tick/1000,here,here+100000000,begin,tick);
            check(when>=here&&when<=here+22*RenderClock.MS&&when>last);
            if(i==0)check(when==here);
            if(when-last==tick)single++;
            last=when;
        }
        check(single>1420);
        long fresh=last+200*RenderClock.MS;
        check(c.wirelessDue(src+18000000,fresh,fresh,0,tick)==fresh);
        check(c.wirelessDue(-1,fresh,fresh,0,tick)==fresh);
        check(c.wirelessDue(Long.MAX_VALUE,fresh,fresh,0,tick)==fresh);
        System.out.println("PASS exclusive HID vs scroll paths, legacy settings, 1440 independent-epoch Wi-Fi timing samples");
    }
    public static void main(String[] args)throws Exception{
        layout();menu();queue();stationaryAndBurst();timing();highRefresh();
        System.out.println("PASS HID axes, menu tap and slide, finger sequence, cancellation, send failure, frame budgets");
    }
}
