package local.padside.touch;

import java.util.ArrayList;
import java.util.Arrays;

// A single sender's Annex B video while its foreground Surface is pending.
// Keep a complete GOP or none. Dropping only the oldest frame breaks references.
final class AirFrameQueue {
    interface Sink {
        void size(int w,int h);
        void frame(byte[] data,boolean h265);
    }
    private static final int MAX_FRAMES=288,MAX_BYTES=16*1024*1024,MAX_CONFIG=128*1024;
    private final ArrayList<byte[]> frames=new ArrayList<>();
    private final byte[][] sets=new byte[3][]; // AVC SPS/PPS or HEVC VPS/SPS/PPS
    private int width,height,bytes;
    private int fallbackWidth=2880,fallbackHeight=1800;
    synchronized void fallback(int w,int h){
        if(w>=320&&w<=4096&&h>=180&&h<=4096&&(long)w*h<=4096L*2560L){
            fallbackWidth=w;fallbackHeight=h;
        }
    }
    private boolean hevc;

    private void dropVideo(){frames.clear();bytes=0;}
    private void reset(){dropVideo();Arrays.fill(sets,null);}
    synchronized void clear(){reset();width=height=0;hevc=false;}
    synchronized void size(int w,int h){
        if(w<320||w>4096||h<180||h>4096||(long)w*h>4096L*2560L)return;
        if(width!=0&&(width!=w||height!=h))reset();
        width=w;height=h;
    }
    private boolean configured(){return sets[0]!=null&&sets[1]!=null&&(!hevc||sets[2]!=null);}
    synchronized boolean ready(){return !frames.isEmpty();}

    private static int start(byte[] data,int from){
        for(int i=from;i+3<data.length;i++){
            if(data[i]==0&&data[i+1]==0&&(data[i+2]==1||(data[i+2]==0&&data[i+3]==1)))return i;
        }
        return data.length;
    }
    private void parameter(int index,byte[] value){
        if(Arrays.equals(sets[index],value))return;
        dropVideo();
        if(sets[index]!=null)Arrays.fill(sets,index,sets.length,null);
        sets[index]=value;
    }
    private int configBytes(){
        int n=0;
        for(byte[] set:sets)if(set!=null)n+=set.length;
        return n;
    }
    synchronized boolean offer(byte[] data,boolean h265){
        if(data==null||data.length<5||data.length>12*1024*1024){reset();return false;}
        if(hevc!=h265){reset();hevc=h265;}
        int length=data.length,video=0,pos=start(data,0);
        if(pos==length){reset();return false;}
        // The native callback supplies one access unit, possibly prefixed
        // with parameter sets. Copy retained ranges before returning to JNI.
        while(pos<length){
            int at=pos+(data[pos+2]==1?3:4);
            if(at+(hevc?2:1)>=length||(data[at]&0x80)!=0){reset();return false;}
            int type=hevc?(data[at]>>>1)&63:data[at]&31;
            if(hevc?type<=31:type>=1&&type<=5){
                boolean idr=hevc?(type==19||type==20):type==5;
                if(idr)dropVideo();
                if(!configured()||(!idr&&frames.isEmpty()))return false;
                if(frames.size()>=MAX_FRAMES||length-video>MAX_BYTES-bytes){dropVideo();return false;}
                frames.add(Arrays.copyOfRange(data,video,length));
                bytes+=length-video;
                return true;
            }
            int next=start(data,at+1);
            int index=type-(hevc?32:7);
            if(index>=0&&index<(hevc?3:2)){
                if(next-pos>MAX_CONFIG){reset();return false;}
                parameter(index,Arrays.copyOfRange(data,pos,next));
                if(configBytes()>MAX_CONFIG){reset();return false;}
                video=next;
            }
            pos=next;
        }
        return ready();
    }
    synchronized void drain(Sink sink){
        try{
            if(!ready())return;
            sink.size(width==0?fallbackWidth:width,height==0?fallbackHeight:height);
            byte[] config=new byte[configBytes()];
            int offset=0;
            for(byte[] set:sets)if(set!=null){
                System.arraycopy(set,0,config,offset,set.length);
                offset+=set.length;
            }
            sink.frame(config,hevc);
            for(byte[] frame:frames)sink.frame(frame,hevc);
        }finally{clear();}
    }
}
