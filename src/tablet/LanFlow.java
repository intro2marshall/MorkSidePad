package local.padside.touch;

/** Feedback for this one authenticated video socket. PING already contains
 * the tablet's monotonic microseconds, so no clock sync or extra probes. */
final class LanFlow {
    static final long CAPABILITY=0x5053514f53303031L; // PSQOS001
    private boolean enabled;
    private int slow,severe,good;
    private long lastEcho,refreshAt;
    private int reported=-1,pressure,band;
    static int band(int mhz){
        if(mhz>=2400&&mhz<=2500)return 24;
        if(mhz>=4900&&mhz<5925)return 50;
        if(mhz>=5925&&mhz<=7125)return 60;
        return 0;
    }
    boolean observe(long echo,long now){
        if(echo==CAPABILITY){
            if(enabled)return false;
            enabled=true;
            return true;
        }
        if(!enabled||echo<=lastEcho||echo>now||now-echo>8_000_000L)return false;
        lastEcho=echo;
        long delay=now-echo;
        severe=delay>=350_000 ? Math.min(2,severe+1):0;
        slow=delay>=135_000 ? Math.min(3,slow+1):0;
        good=delay<=65_000 ? Math.min(10,good+1):0;
        if(severe>=2)pressure=2;
        else if(slow>=3)pressure=Math.max(pressure,1);
        else if(good>=10&&pressure>0){pressure--;good=0;}
        return true;
    }
    boolean refreshDue(long now){return enabled&&now>=refreshAt;}
    void sample(int frequency,long now){
        band=band(frequency);
        refreshAt=now+15_000_000L;
        // The Mac may roam even when the tablet stays on one band.
        reported=-1;
    }
    int pending(){return enabled&&reported!=pressure ? (band<<8)|pressure:-1;}
    void sent(){reported=pressure;}
}
