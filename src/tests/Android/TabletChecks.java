package local.padside.touch;

import java.io.File;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.Random;

/** JVM regression coverage. No tablet, network or user accounts are required. */
public final class TabletChecks {
    static int checks;
    static void check(boolean ok){if(!ok)throw new AssertionError("check "+(checks+1));checks++;}
    static void reject(Runnable f){
        try{f.run();throw new AssertionError("accepted invalid data");}catch(IllegalArgumentException expected){checks++;}
    }
    static void geometry(){
        Random random=new Random(391730);
        for(int i=0;i<5000;i++){
            int w=640+random.nextInt(6800), h=400+random.nextInt(3500);
            double scale=.1+random.nextDouble();
            int[] size=PanelProfile.fit(w,h,scale);
            if(size==null)continue;
            check(size[0]<=w && size[1]<=h && PanelProfile.validSize(size[0],size[1]));
            check(Math.abs(size[0]/(double)w - size[1]/(double)h)<=2.0/Math.min(w,h));
        }
        check(PanelProfile.fit(105,900,1)==null);
        check(PanelProfile.fit(3000,2000,Double.NaN)==null);
        check(PanelProfile.fit(320,320,1)!=null);
        check(PanelProfile.fit(8192,5120,1)[0]==4096);
        check(!PanelProfile.validSize(3200,4096));
        check(!PanelProfile.validSize(2301,1600));
        check(PanelProfile.dpi(309.05f,308.92f,240)==309);
        check(PanelProfile.dpi(0,270,240)==240);
        check(PanelProfile.dpi(Float.NaN,270,0)==160);
        int[] rates=PanelProfile.rates(new float[]{120,119.94f,144,60,0,90,Float.NaN},59.9f);
        check(Arrays.equals(rates,new int[]{60,90,120,144}));
        check(Arrays.equals(PanelProfile.candidates(rates,0),new int[]{144,120,90,60,30}));
        check(Arrays.equals(PanelProfile.candidates(rates,90),new int[]{90,60,30}));
        check(Arrays.equals(PanelProfile.candidates(new int[]{120},60),new int[]{60,30}));
        check(PanelProfile.targetPanel(new int[]{90,120,144},60)==120);
        check(PanelProfile.targetPanel(new int[]{60,90,120,144},90)==90);
        check(PanelProfile.targetPanel(new int[]{60,144},120)==144);
        check(PanelProfile.airName("Mi (6)\nPro").equals("MorkSidePad - Mi 6Pro"));
        check(PanelProfile.airName(null).endsWith("Android"));
        check(PanelProfile.airName("x".repeat(90)).length()<=42);
        for(int[] geometry:new int[][]{{2880,1800},{2560,1600},{2560,1440},{2048,1536},{2360,1640},
            {3840,2160},{4096,2560},{1440,2560},{320,320}}){
            for(int codec:new int[]{1,2,3})for(boolean wifi:new boolean[]{true,false}){
                int rate=wifi?60:144;
                PanelProfile p=new PanelProfile(geometry[0],geometry[1],309,rates,rate,codec);
                ByteBuffer b=ByteBuffer.wrap(p.hello(wifi));
                check(b.remaining()==15&&b.get()==1&&b.getInt()==10&&b.getShort()==2);
                check(b.getShort()==geometry[0]&&b.getShort()==geometry[1]&&b.getShort()==309);
                check((b.get()&255)==rate&&(b.get()&255)==(codec|(wifi?128:0))&&!b.hasRemaining());
                check(p.report().endsWith(",309,60|90|120|144"));
            }
        }
        reject(()->new PanelProfile(800,600,260,rates,146,2));
        reject(()->new PanelProfile(800,600,0,rates,60,2));
        reject(()->new PanelProfile(800,600,260,rates,60,4));
        reject(()->new PanelProfile(800,600,260,new int[0],60,2));
        System.out.println("PASS arbitrary display geometry, DPI, refresh tiers, HELLO v2 and AirPlay name");
    }
    static void negotiation(){
        PanelProfile panel=new PanelProfile(2880,1800,309,new int[]{60,90,120,144},144,3);
        check(PanelProfile.streamLimit(true,true,60,true,144)==144);
        check(PanelProfile.streamLimit(true,false,144,true,144)==60);
        check(PanelProfile.streamLimit(false,true,90,true,144)==90);
        check(PanelProfile.streamLimit(false,false,30,false,144)==30);
        check(PanelProfile.streamLimit(false,true,120,false,144)==60);
        check(PanelProfile.streamLimit(true,true,60,true,30)==30);
        PanelProfile.DecoderSupport limited=(w,h,hz,mask)->hz>120?0:hz>60?1:3;
        PanelProfile selected=panel.negotiate(2880,1800,144,3,limited);
        check(selected.report().equals("2880,1800,309,60|90|120")&&selected.fps==120&&selected.codecs==1);
        check(panel.negotiate(2880,1800,60,3,limited).report().equals("2880,1800,309,60"));
        check(panel.negotiate(2880,1800,144,2,limited).report().equals("2880,1800,309,60"));
        check(panel.negotiate(2880,1800,144,3,(w,h,r,a)->0)==null);
        check(panel.negotiate(2880,1800,144,3,(w,h,r,a)->r==30?1:0).fps==30);
        PanelProfile smaller=panel.negotiate(2880,1800,144,3,(w,h,r,a)->w<=1920&&r<=60?2:0);
        check(smaller.width==1920&&smaller.height==1200&&smaller.dpi==206&&smaller.fps==60&&smaller.codecs==2);
        PanelProfile fixed=new PanelProfile(1920,1080,222,new int[]{165},144,3);
        check(fixed.negotiate(1920,1080,144,3,(w,h,r,a)->2).report().equals("1920,1080,222,60|144"));
        check(fixed.negotiate(1920,1080,60,3,(w,h,r,a)->2).report().equals("1920,1080,222,60"));
        System.out.println("PASS per-link limits, decoder-filtered panel discovery and negotiated stream geometry");
    }
    static Outbound contact(java.io.DataOutputStream writer,int action,int count,int x){
        return new Outbound(writer,ByteBuffer.allocate(12).put((byte)3).putInt(7).put((byte)action)
                .put((byte)0).put((byte)count).putShort((short)x).putShort((short)0).array());
    }
    static void congestion(){
        java.io.DataOutputStream usb=new java.io.DataOutputStream(new java.io.ByteArrayOutputStream());
        java.io.DataOutputStream wifi=new java.io.DataOutputStream(new java.io.ByteArrayOutputStream());
        java.util.concurrent.BlockingDeque<Outbound> out=new java.util.concurrent.LinkedBlockingDeque<>(128);
        for(java.io.DataOutputStream target:new java.io.DataOutputStream[]{usb,wifi}){
            for(int move:new int[]{1,ScrollGate.MOVE}){
                out.clear();
                Outbound start=contact(target,move-1,1,0);
                check(start.submit(out));
                for(int x=1;x<=2400;x++)check(contact(target,move,1,x).submit(out));
                check(out.size()==24&&out.getFirst()==start);
                check(ByteBuffer.wrap(out.getLast().bytes).getShort(8)==2400);
                Outbound lift=contact(target,move+1,1,2400);
                check(lift.submit(out)&&out.size()==25&&out.getLast()==lift);
                check(contact(target,move,1,0).submit(out)&&out.size()==26);
                check(contact(target==usb?wifi:usb,move,1,1).submit(out)&&out.size()==27);
                check(contact(target,move,1,2).submit(out)&&out.size()==28);
                check(contact(target,move,2,3).submit(out)&&out.size()==29);
                check(contact(target,move,2,4).submit(out)&&out.size()==30);
                check(contact(target,move,1,5).submit(out)&&out.size()==31);
                check(contact(target,move==1?ScrollGate.MOVE:1,1,6).submit(out)&&out.size()==32);
                Outbound barrier=new Outbound(target,new byte[]{5,0,0,0,0});
                check(barrier.submit(out)&&out.size()==33);
                check(contact(target,move,1,7).submit(out)&&out.size()==34);
                for(int i=34;i<128;i++)check(contact(target,3,1,i).submit(out));
                check(!contact(target,2,1,1).submit(out)&&out.size()==128);
            }
        }
        System.out.println("PASS 2400-move bursts on paused USB and Wi-Fi senders, latest position and all edges retained");
    }
    static void contacts(){
        for(int[] p:new int[][]{{2880,1800},{2560,1440},{2560,1600},{2048,1536},{2360,1640},{3840,2160},{4096,2560},{1920,1280}}){
            for(double scale:new double[]{1,.89,.75}){
                int w=(int)(p[0]*scale)&~1,h=(int)(p[1]*scale)&~1;
                TouchTuning tuning=new TouchTuning(w,h,58,28,p[0],p[1]);
                check(tuning.quickScroll&&tuning.remember&&tuning.feedback);
                check(tuning.menuPixels(p[1])==Math.round(58*p[1]/1800f));
                for(int x=0;x<=p[0];x++){
                    int hid=tuning.x(x,p[0]);
                    check(Math.abs(hid/32767.0*p[0]*p[0]/w-x)<.1);
                }
                for(int y=0;y<=p[1];y++){
                    int hid=tuning.y(y,p[1]);
                    check(Math.abs(hid/32767.0*p[1]*p[1]/h-y)<.1);
                }
            }
        }
        reject(()->new TouchTuning(1600,1200,55,1,2880,1800));
        reject(()->new TouchTuning(1280,1280,55,1,1280,1280));
        reject(()->new TouchTuning(4000,1000,55,1,4000,1000));
        reject(()->new TouchTuning(4000,2000,55,3,4000,2000));
        System.out.println("PASS aspect validation and calibrated HID taps including menu and edge positions");
    }
    static void telemetry(){
        long start=400_000_000L,ms=1_000_000L;
        FrameTelemetry t=new FrameTelemetry();
        // Delayed finger-up before a batch of render notifications.
        t.touch(true,start+250*ms);t.touch(false,start+1250*ms);
        FrameTelemetry.Window window=null;
        for(int i=0;i<=200;i++){
            t.released(i);
            if(i%20!=1)window=t.rendered(i,start+i*10*ms);
        }
        check(window!=null&&window.duration==2000&&window.rendered==190&&window.dropped==10);
        check(window.touched==1000&&window.touchFrames==95&&window.fps()==95);
        ByteBuffer b=ByteBuffer.wrap(window.packet());
        check(b.get()==11&&b.getInt()==10&&b.getShort()==2000&&b.getShort()==190&&
            b.getShort()==10&&b.getShort()==1000&&b.getShort()==95&&!b.hasRemaining());
        check(t.rendered(Long.MAX_VALUE,start+10_000*ms)==null);
        check(t.rendered(250,start+10_000*ms)==null);
        check(t.rendered(251,start+9_000*ms)==null);
        check(!new FrameTelemetry.Window(2000,5,0,0,0).overloaded(144));
        check(!new FrameTelemetry.Window(2000,270,18,0,0).overloaded(144));
        check(new FrameTelemetry.Window(2000,125,160,0,0).overloaded(144));
        check(!new FrameTelemetry.Window(2000,60,60,0,0).overloaded(60));
        for(int fps:new int[]{30,60,90,120,144}) {
            FrameTelemetry stream=new FrameTelemetry();stream.touch(true,start);
            for(int i=0;i<=fps*2;i++){
                stream.released(i);
                window=stream.rendered(i,start+Math.round(i*1_000_000_000.0/fps));
            }
            check(window!=null&&window.touched==2000&&window.touchFrames==fps*2);
            check(window.dropped==0&&window.fps()==fps);
            RenderClock clock=new RenderClock();
            long tick=Math.round(1e9/fps),last=0;
            for(int i=0;i<700;i++){
                long base=start+i*tick;
                long now=base+(5+i%3)*ms;
                long due=clock.due((base+40*ms)/1000,now,RenderClock.AUTO,now+ms,start,tick);
                check(due>=now&&due<=now+22*ms&&due>last);
                last=due;
            }
        }
        System.out.println("PASS frame callback clock, finger/down split, bounded jitter across 30/60/90/120/144 Hz");
    }
    static void ownership()throws Exception{
        File dir=Files.createTempDirectory("mork-projection-").toFile();
        try(ProjectionLease a=new ProjectionLease(dir);ProjectionLease b=new ProjectionLease(dir)){
            check(!ProjectionLease.busy(dir));
            check(a.enter()&&a.enter()&&ProjectionLease.busy(dir));
            check(!b.enter()&&ProjectionLease.busy(dir));
            a.close();check(!ProjectionLease.busy(dir)&&b.enter());
            check(!a.enter());b.close();check(a.enter());
        }finally{
            Files.deleteIfExists(new File(dir,"projection-v1.lock").toPath());
            Files.deleteIfExists(dir.toPath());
        }
        System.out.println("PASS USB, Wi-Fi and AirPlay ownership exclusion and explicit release");
    }
    public static void main(String[] args)throws Exception{
        geometry();negotiation();congestion();contacts();telemetry();ownership();
        System.out.println("PASS "+checks+" tablet assertions");
    }
}
