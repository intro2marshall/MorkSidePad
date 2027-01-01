package local.padside.touch;

// Only geometry and relative times. No Android dependencies, gesture history,
// pressure, coordinates on disk, or app-specific data.
final class TabletStroke {
    static final int UP=1, DOWN=2, LEFT=3, RIGHT=4, IN=5, OUT=6, HOLD=7;
    static final long JOIN_MS=330, LIMIT_MS=2800, HOLD_MS=370;
    private final int[] ids=new int[5];
    private final float[] startX=new float[5],startY=new float[5];
    private int count,shape,limit;
    private boolean rejected,lifting,tapCandidate;
    private long firstTap=-1;
    private float tapX,tapY;
    void breakPair(){firstTap=-1;}
    private long down,last,pinched=-1;
    private float initial,scale,x,y,holdX,holdY,holdSpan;
    int fingers(){return count;}
    float x(){return x;}
    float y(){return y;}
    boolean invalid(){return rejected;}
    void begin(long time,int width,int height){
        begin(time,width,height,false);
    }
    void begin(long time,int width,int height,boolean five){
        limit=five?5:4;
        count=shape=0;rejected=width<=0||height<=0;lifting=false;
        down=last=time;pinched=-1;scale=Math.min(width,height);tapCandidate=true;
    }
    void cancel(){rejected=true;shape=0;}

    // Additional fingers arriving before movement replace the baseline.
    // Reject a late extra finger, palm contact, recycled id, or re-grip.
    void join(int n,long time,int[] id,float[] px,float[] py){
        if(rejected)return;
        if(lifting||time<last||time-down>JOIN_MS||n<3||n>limit||n!=Math.max(3,count+1)||
           shape!=0){cancel();return;}
        if(n==5){
            if(!tapCandidate){cancel();return;}
            for(int j=0;j<count;j++){
                int i=0;while(i<n&&id[i]!=ids[j])i++;
                if(i==n){cancel();return;}
            }
        }
        last=time;count=n;
        float sx=0,sy=0;
        for(int i=0;i<n;i++){
            for(int k=0;k<i;k++)if(id[i]==id[k]){cancel();return;}
            ids[i]=id[i];startX[i]=px[i];startY[i]=py[i];
            sx+=px[i];sy+=py[i];
        }
        x=sx/n;y=sy/n;
        initial=span(n,px,py,x,y);
        if(!Float.isFinite(initial)||initial<scale*.022f)cancel();
    }
    private static float span(int n,float[] px,float[] py,float x,float y){
        float d=0;
        for(int i=0;i<n;i++){
            float dx=px[i]-x,dy=py[i]-y;
            d+=dx*dx+dy*dy;
        }
        return (float)Math.sqrt(d/n);
    }
    // Samples all fingers before the first lift. Later lifts must not turn a
    // pinch into a swipe or a four-finger chord into a three-finger chord.
    void move(int n,long time,int[] id,float[] px,float[] py,boolean lift){
        if(rejected||lifting)return;
        if(n!=count||count<3||time<last||time-down>LIMIT_MS){cancel();return;}
        last=time;lifting=lift;
        int seen=0;
        float sx=0,sy=0;
        for(int i=0;i<n;i++){
            int j=0;
            while(j<n&&ids[j]!=id[i])j++;
            if(j==n||(seen&(1<<j))!=0){cancel();return;}
            if(Math.hypot(px[i]-startX[j],py[i]-startY[j])>scale*.019f)tapCandidate=false;
            seen|=1<<j;
            sx+=px[i];sy+=py[i];
        }
        sx/=n;sy/=n;
        float r=span(n,px,py,sx,sy);
        float dx=sx-x,dy=sy-y,dist=(float)Math.hypot(dx,dy);
        float change=r-initial,amount=Math.abs(change);
        float large=Math.max(Math.abs(dx),Math.abs(dy)),small=Math.min(Math.abs(dx),Math.abs(dy));
        shape=0;
        if(amount>=Math.max(scale*.029f,initial*.23f) && dist<amount*1.15f){
            shape=change>0?OUT:IN;
        }else if(large>=scale*.056f && large>=small*1.32f && amount<dist*.51f){
            // One stray finger or a pivot is insufficient. All must travel
            // along the dominant axis, independently of pointer ordering.
            boolean horizontal=Math.abs(dx)>Math.abs(dy);
            float axis=horizontal?dx:dy;
            for(int i=0;i<n;i++){
                int j=0;while(ids[j]!=id[i])j++;
                float step=horizontal?px[i]-startX[j]:py[i]-startY[j];
                if(step/axis<.34f){pinched=-1;return;}
            }
            shape=horizontal?(dx<0?LEFT:RIGHT):(dy<0?UP:DOWN);
        }
        if(shape!=IN||n!=4){pinched=-1;return;}
        if(pinched<0||Math.hypot(sx-holdX,sy-holdY)>scale*.032f||Math.abs(r-holdSpan)>scale*.024f){
            pinched=time;holdX=sx;holdY=sy;holdSpan=r;
        }
        if(time-pinched>=HOLD_MS)shape=HOLD;
    }
    int finish(long time){
        boolean valid=!rejected&&lifting&&time>=last&&time-down<=LIMIT_MS&&time-last<=550;
        int result=valid?shape:0;
        if(count==5&&result!=LEFT&&result!=RIGHT&&result!=UP)result=0;
        if(valid&&count==3&&tapCandidate&&shape==0&&time-down<=250){
            if(firstTap>=0&&down>firstTap&&down-firstTap<=310&&Math.hypot(x-tapX,y-tapY)<scale*.078f){
                result=8;breakPair();
            }else{firstTap=time;tapX=x;tapY=y;}
        }else breakPair();
        cancel();
        return result;
    }
}
