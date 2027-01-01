package local.padside.touch;

// The relay expresses Mac capture times on the tablet's monotonic clock.
// Its 40 ms offset is a reference, not a mandatory playout delay.
final class RenderClock {
    static final long MS=1000000L,REFERENCE=40*MS,PERIOD=6944444L;
    static final int AUTO=0,FAST=1,SMOOTH=2;
    private long lastArrival,lastBase,previous,transit;
    private long lanOffset,lanSource,lanAt;
    // Preserve the Mac's capture intervals even when several TLS packets arrive
    // together. Only differences are meaningful across these two clock epochs.
    // Track the recent minimum path time without delaying the first new frame.
    long wirelessDue(long ptsUs,long now,long touchedUntil,long expected,long period) {
        if(ptsUs<=0 || ptsUs>Long.MAX_VALUE/2000L)return now;
        long src=ptsUs*1000L;
        long offset=now-src;
        boolean reset=lanAt==0 || now-lanAt>75*MS || src<=lanSource || src-lanSource>75*MS ||
                Math.abs(offset-lanOffset)>45*MS;
        lanOffset=reset ? offset : Math.min(lanOffset+30000L,offset);
        lanAt=now;lanSource=src;
        if(reset){lastArrival=0;moving=false;}
        return due((src+lanOffset+REFERENCE)/1000L,now,AUTO,touchedUntil,expected,period);
    }
    private int lastMode=-1;
    private boolean moving;
    private int sparse;
    private static long cap(long x,long lo,long hi){return Math.max(lo,Math.min(hi,x));}
    static long nearest(long point,long anchor,long tick){
        return anchor+Math.floorDiv(point-anchor+tick/2,tick)*tick;
    }
    long due(long presentationUs,long now,int mode,long touchedUntil){
        return due(presentationUs,now,mode,touchedUntil,0,PERIOD);
    }
    long due(long presentationUs,long now,int mode,long touchedUntil,long expected,long period){
        long ref=presentationUs>0&&presentationUs<=Long.MAX_VALUE/1000L ? presentationUs*1000L:0L;
        long tick=period>=4_000_000L&&period<=34*MS?period:PERIOD;
        boolean paced=ref>=now-100*MS && ref<=now+85*MS;
        long base=ref-REFERENCE,step=base-lastBase,arrival=now-lastArrival;
        boolean fresh=lastArrival==0||arrival>60*MS||!paced||step<=0||step>60*MS;
        long lag=cap(now-base,0,50*MS);
        if(fresh||mode!=lastMode){
            transit=lag;moving=false;sparse=0;
        }else{
            // One delayed packet should not increase the next second of latency.
            transit+=cap(lag-transit,-3*MS,4*MS)/10;
        }
        lastBase=base;lastArrival=now;lastMode=mode;
        // A view that is redrawn only for AppKit moves often supplies
        // 60 positions/s. Those frames are already far enough apart.
        // Preserve pacing for an isolated loss in a fast animation.
        boolean active=now<touchedUntil;
        if(!fresh&&step>tick+tick/2)sparse=Math.min(3,sparse+1);
        else sparse=0;
        long stamp=now;
        if(mode==SMOOTH&&paced){
            stamp=cap(base+REFERENCE,now,now+34*MS);
        }else if(mode==AUTO&&tick<16*MS&&paced&&!fresh&&step<=tick*3+tick/2&&arrival<38*MS&&!(active&&sparse>=2)){
            // Deadline is halfway between two panel VSYNCs. Small jitter in
            // transport or decoding must not crowd two frames onto one tick.
            long lead=active?14500000L:18500000L;
            if(step>tick+tick/2)lead=active?5*MS:9*MS;
            long ideal=base+transit+lead;
            long anchor=(expected>=now-600*MS&&expected<=now+65*MS)?expected-tick/2:0;
            if(moving && previous>=now-40*MS){
                int count=(int)cap((step+tick/2)/tick,1,3);
                long next=previous+tick*count;
                if(anchor!=0)next=nearest(next,anchor,tick);
                // Hysteresis, so a late packet never starts a cycle of
                // repeated drops and duplicated display intervals.
                if(next>ideal+tick+tick/3)next-=tick;
                if(next<ideal-tick-tick/3)next+=tick;
                stamp=next;
            }else stamp=anchor!=0?nearest(ideal,anchor,tick):ideal;
            long ceiling=now+(active?22*MS:27*MS);
            if(stamp<now+2*MS||stamp>ceiling){
                long wanted=cap(ideal,Math.min(now+tick,ceiling-tick/2),ceiling-tick/2);
                stamp=anchor!=0?nearest(wanted,anchor,tick):wanted;
            }
            stamp=cap(stamp,now,ceiling);
            moving=true;
        }else moving=false;
        // Idle or isolated response: submit now. No stale playout budget.
        if(previous>now&&previous<now+34*MS)stamp=Math.max(stamp,previous+1);
        previous=stamp;
        return stamp;
    }
}
