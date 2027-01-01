package local.padside.touch;

import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.view.Surface;
import java.nio.ByteBuffer;
import java.util.Arrays;

// A separate decoder for screen video only. It never references the USB
// connection, credentials, microphone, keyboard or input transport.
final class AirPicture {
    interface Events {
        void frame(int width,int height,boolean hevc);
        void inputRate(double rate,int preferred);
        boolean pacing();
        void error();
    }
    private final AirCadence cadence=new AirCadence();
    private final Surface screen;
    private final Events events;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private volatile MediaCodec active;
    private volatile boolean closed;
    private int width=1920,height=1080,maximum=60;
    synchronized void panel(int width,int height,int fps){
        size(width,height);
        maximum=PanelProfile.limit(fps);
    }
    private byte[] config;
    private boolean hevc;
    private long pts,lastArrival,gapMax;
    private int gaps;
    private Thread output;
    AirPicture(Surface screen,Events events){this.screen=screen;this.events=events;}
    synchronized void size(int w,int h){
        if(w>=320&&w<=4096&&h>=180&&h<=4096&&(long)w*h<=4096L*2560L){
            width=w;height=h;
        }
    }
    private void fail(){
        if(!closed){closed=true;ui.post(events::error);}
    }
    // MediaCodec expects Annex B parameter sets before the first picture.
    static int header(byte[] data,boolean h265){
        boolean parameters=false;
        for(int i=0;i+4<data.length;i++){
            if(data[i]!=0||data[i+1]!=0)continue;
            int at=data[i+2]==1?i+3:data[i+2]==0&&data[i+3]==1?i+4:0;
            if(at==0)continue;
            int type=h265?(data[at]>>>1)&63:data[at]&31;
            if(h265 ? type<=31 : type>=1&&type<=5)return parameters?i:0;
            if(h265 ? type>=32&&type<=34 : type==7||type==8)parameters=true;
            i=at;
        }
        return parameters?data.length:0;
    }
    synchronized void frame(byte[] data,boolean h265){
        if(closed||!screen.isValid()||data==null||data.length<5||data.length>12*1024*1024)return;
        try{
            if(config==null||hevc!=h265||data.length>100){
                int size=header(data,h265);
                if(size>0&&size<=128*1024){
                    byte[] next=Arrays.copyOf(data,size);
                    if(hevc!=h265||!Arrays.equals(next,config)){
                        release();
                        config=next;hevc=h265;
                    }
                    if(size==data.length)return;
                }
            }
            if(config==null||hevc!=h265)return;
            if(active==null)start();
            MediaCodec decoder=active;
            long now=System.nanoTime(),gap=now-lastArrival;
            if(gap>450_000_000L){gapMax=0;gaps=0;}
            else if(gap>0){gapMax=Math.max(gapMax,gap);if(gap>32_000_000L)gaps++;}
            lastArrival=now;
            double rate=cadence.sample(now,maximum>=120);
            if(rate>0){
                android.util.Log.i("PadSideAir","video arrival max ms "+gapMax/1_000_000L+" pauses "+gaps);
                gapMax=0;gaps=0;
                final int preferred=Math.min(cadence.preferred,maximum);
                ui.post(()->{if(!closed&&active==decoder)events.inputRate(rate,preferred);});
            }
            int id=decoder.dequeueInputBuffer(55000);
            if(id<0){fail();return;}
            ByteBuffer in=decoder.getInputBuffer(id);
            if(in==null||in.capacity()<data.length){fail();return;}
            in.clear();in.put(data);
            pts=Math.max(pts+1,System.nanoTime()/1000L);
            decoder.queueInputBuffer(id,0,data.length,pts,0);
        }catch(Exception ex){fail();}
    }
    private void start()throws Exception{
        String mime=hevc?MediaFormat.MIMETYPE_VIDEO_HEVC:MediaFormat.MIMETYPE_VIDEO_AVC;
        MediaFormat f=MediaFormat.createVideoFormat(mime,(width+15)&~15,(height+15)&~15);
        int pps=hevc?-1:VideoCapabilities.avcPpsOffset(config);
        if(pps>0){
            f.setByteBuffer("csd-0",ByteBuffer.wrap(Arrays.copyOf(config,pps)));
            f.setByteBuffer("csd-1",ByteBuffer.wrap(Arrays.copyOfRange(config,pps,config.length)));
        }else f.setByteBuffer("csd-0",ByteBuffer.wrap(config));
        f.setInteger(MediaFormat.KEY_LOW_LATENCY,1);
        f.setInteger(MediaFormat.KEY_PRIORITY,0);
        f.setInteger(MediaFormat.KEY_OPERATING_RATE,maximum);
        f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE,6*1024*1024);
        final int w=width,h=height;
        final boolean h265=hevc;
        MediaCodec started=null;
        for(int trial=0;trial<2;trial++){
            MediaCodec candidate=MediaCodec.createDecoderByType(mime);
            try{
                candidate.configure(f,screen,null,0);
                candidate.start();
                started=candidate;break;
            }catch(Exception e){
                candidate.release();
                if(trial!=0||!screen.isValid())throw e;
                f.removeKey(MediaFormat.KEY_LOW_LATENCY);
                f.removeKey(MediaFormat.KEY_PRIORITY);
                f.removeKey(MediaFormat.KEY_OPERATING_RATE);
            }
        }
        final MediaCodec codec=started;
        if(codec==null)throw new IllegalStateException();
        active=codec;
        codec.setOnFrameRenderedListener((current,stamp,nanos)->{
            if(closed||current!=active||stamp==Long.MAX_VALUE)return;
            int fw=outputWidth,fh=outputHeight;
            if(fw>0&&fh>0&&(shownWidth!=fw||shownHeight!=fh)){
                shownWidth=fw;shownHeight=fh;
                events.frame(fw,fh,h265);
            }
        },ui);
        outputWidth=w;outputHeight=h;shownWidth=shownHeight=0;
        output=new Thread(()->drain(codec,w,h,h265),"padside AirPlay video");
        output.start();
    }
    private volatile int outputWidth,outputHeight,shownWidth,shownHeight;
    private void drain(MediaCodec codec,int w,int h,boolean h265){
        Process.setThreadPriority(Process.THREAD_PRIORITY_DISPLAY);
        MediaCodec.BufferInfo info=new MediaCodec.BufferInfo();
        AirPacer pacer=new AirPacer();
        long start=System.nanoTime(),worst=0,total=0;
        int decoded=0,timed=0;
        try{
            while(active==codec&&!closed){
                int id=codec.dequeueOutputBuffer(info,15000);
                if(active!=codec||closed)return;
                if(id==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED){
                    MediaFormat f=codec.getOutputFormat();
                    w=f.getInteger(MediaFormat.KEY_WIDTH,w);
                    h=f.getInteger(MediaFormat.KEY_HEIGHT,h);
                    w=f.getInteger("crop-right",w-1)+1-f.getInteger("crop-left",0);
                    h=f.getInteger("crop-bottom",h-1)+1-f.getInteger("crop-top",0);
                    outputWidth=w;outputHeight=h;
                }
                if(id<0)continue;
                long now=System.nanoTime(),due=pacer.due(now,events.pacing());
                if(due>now){codec.releaseOutputBuffer(id,due);timed++;}
                else codec.releaseOutputBuffer(id,true);
                long delay=Math.max(0,now/1000L-info.presentationTimeUs);
                worst=Math.max(worst,delay);total+=delay;decoded++;
                if(now-start>=2_000_000_000L){
                    android.util.Log.i("PadSideAir","video decode count "+decoded+" avg us "+total/decoded+
                        " max us "+worst+" timed "+timed);
                    start=now;worst=total=decoded=timed=0;
                }
            }
        }catch(RuntimeException e){if(active==codec)fail();}
    }
    private void release(){
        MediaCodec old=active;
        active=null;
        if(old==null)return;
        if(output!=null)try{output.join(120);}catch(InterruptedException e){Thread.currentThread().interrupt();}
        try{old.stop();}catch(RuntimeException ignored){}
        try{old.release();}catch(RuntimeException ignored){}
    }
    synchronized void close(){closed=true;release();}
}
