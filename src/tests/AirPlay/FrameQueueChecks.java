package local.padside.touch;

import java.util.Arrays;

final class FrameQueueChecks {
    private static int checks;
    private static void check(boolean pass){if(!pass)throw new AssertionError("check "+(checks+1));checks++;}
    private static byte[] nal(boolean hevc,int type,int tag){
        return hevc?new byte[]{0,0,0,1,(byte)(type<<1),1,(byte)tag}:
            new byte[]{0,0,1,(byte)(0x60|type),(byte)tag};
    }
    private static byte[] join(byte[]... packets){
        int total=0;
        for(byte[] p:packets)total+=p.length;
        byte[] data=new byte[total];int pos=0;
        for(byte[] p:packets){System.arraycopy(p,0,data,pos,p.length);pos+=p.length;}
        return data;
    }
    private static void replay(AirFrameQueue queue,int w,int h,boolean hevc,byte[]... expected){
        class Capture implements AirFrameQueue.Sink {
            int pos=-1;
            public void size(int width,int height){check(pos++==-1&&w==width&&h==height);}
            public void frame(byte[] data,boolean h265){
                check(pos>=0&&pos<expected.length&&h265==hevc&&Arrays.equals(data,expected[pos++]));
            }
        }
        Capture c=new Capture();queue.drain(c);
        check(c.pos==(expected.length==0?-1:expected.length)&&!queue.ready());
        queue.drain(c);check(c.pos==(expected.length==0?-1:expected.length));
    }
    private static void format(boolean hevc){
        AirFrameQueue q=new AirFrameQueue();
        byte[] vps=hevc?nal(true,32,1):new byte[0],sps=nal(hevc,hevc?33:7,2),pps=nal(hevc,hevc?34:8,3);
        byte[] cfg=join(vps,sps,pps),idr=nal(hevc,hevc?19:5,4),p=nal(hevc,1,5);
        byte[] idr2=nal(hevc,hevc?20:5,6);
        check(!q.offer(idr,hevc)&&!q.ready());
        if(hevc)check(!q.offer(vps,true));
        check(!q.offer(sps,hevc)&&!q.offer(idr,hevc));
        check(!q.offer(pps,hevc)&&!q.offer(p,hevc));
        if(hevc)check(!q.offer(nal(true,21,1),true));
        check(q.offer(idr,hevc)&&q.ready());
        q.size(2304,1440);q.size(2304,1440);
        check(q.offer(cfg,hevc)&&q.offer(p,hevc));
        replay(q,2304,1440,hevc,cfg,idr,p);

        byte[] packed=join(cfg,idr),copy=p.clone();
        check(q.offer(packed,hevc)&&q.offer(copy,hevc));
        Arrays.fill(packed,(byte)0);Arrays.fill(copy,(byte)0);
        replay(q,2880,1800,hevc,cfg,idr,p);
        check(q.offer(join(cfg,idr),hevc)&&q.offer(p,hevc)&&q.offer(idr2,hevc));
        replay(q,2880,1800,hevc,cfg,idr2);

        q.size(2880,1800);check(q.offer(join(cfg,idr),hevc));
        q.size(2304,1440);check(!q.ready()&&!q.offer(idr,hevc));
        check(q.offer(join(cfg,idr),hevc));
        byte[] changed=nal(hevc,hevc?33:7,77);
        check(!q.offer(changed,hevc)&&!q.offer(p,hevc)&&!q.offer(idr,hevc));
        check(q.offer(join(pps,idr),hevc));
        replay(q,2304,1440,hevc,join(vps,changed,pps),idr);
        check(q.offer(join(cfg,idr),hevc));
        check(!q.offer(nal(!hevc,hevc?5:19,8),!hevc));
        replay(q,0,0,hevc);
        check(q.offer(join(cfg,idr),hevc));q.clear();
        check(!q.offer(p,hevc)&&!q.offer(idr,hevc)&&!q.ready());
        System.out.println("PASS "+(hevc?"HEVC":"AVC")+" separate and combined headers, copied buffers, latest IDR, size, format and configuration change");
    }
    public static void main(String[] args){
        format(false);format(true);
        AirFrameQueue q=new AirFrameQueue();
        byte[] cfg=join(nal(false,7,1),nal(false,8,2)),idr=nal(false,5,3),p=nal(false,1,4);
        byte[] packed=join(cfg,idr);
        check(q.offer(packed,false));
        for(int i=1;i<288;i++)check(q.offer(p,false));
        check(!q.offer(p,false)&&!q.offer(p,false));
        check(q.offer(idr,false));replay(q,2880,1800,false,cfg,idr);
        byte[] block=Arrays.copyOf(p,1024*1024);
        check(q.offer(packed,false));
        for(int i=1;i<16;i++)check(q.offer(block,false));
        check(!q.offer(block,false)&&!q.ready());
        check(q.offer(idr,false));replay(q,2880,1800,false,cfg,idr);
        for(byte[] invalid:new byte[][]{null,new byte[0],new byte[7],new byte[]{0,0,0,1,7},
                new byte[]{0,0,1,(byte)0xff,0},Arrays.copyOf(cfg,128*1024+1),Arrays.copyOf(idr,12*1024*1024+1)}){
            check(q.offer(packed,false));check(!q.offer(invalid,false));replay(q,0,0,false);
        }
        check(q.offer(packed,false));
        try{
            q.drain(new AirFrameQueue.Sink(){
                public void size(int w,int h){}
                public void frame(byte[] data,boolean hevc){throw new IllegalStateException();}
            });
            throw new AssertionError("sink error lost");
        }catch(IllegalStateException expected){check(!q.ready()&&!q.offer(idr,false));}
        System.out.println("PASS count and byte limits, bad input, missing references, recovery and cleanup. "+checks+" checks");
    }
}
