package local.padside.touch;

// One target time per real decoder output. Never copy, synthesize or hold
// frames during a gesture. Re-lock after a burst, pause or source change.
final class AirPacer {
    private static final long STEP=16_666_667L, GUARD=8_333_333L;
    private long previous,target;
    long due(long now,boolean enabled){
        long delta=now-previous;
        previous=now;
        if(!enabled||delta<4_000_000L||delta>32_000_000L){
            target=0;return now;
        }
        if(target==0)target=now+GUARD;
        else{
            target+=STEP;
            long lead=target-now;
            if(lead<0||lead>=STEP){target=0;return now;}
            // Follow slow drift while leaving per-frame network jitter alone.
            target+=Math.max(-65_000L,Math.min(65_000L,(GUARD-lead)/50));
        }
        return target;
    }
}
