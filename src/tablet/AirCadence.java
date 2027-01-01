package local.padside.touch;

// Estimate the rate of original access units, never the display refresh or
// animation timer. Ignore idle intervals when deciding how to pace a stream.
final class AirCadence {
    private long start,last;
    private int frames,slow,fast;
    int preferred=144;
    double sample(long t,boolean supports120){
        if(start==0||t<=last||t-last>450_000_000L){
            last=start=t;frames=slow=fast=0;return 0;
        }
        last=t;frames++;
        long interval=t-start;
        if(interval<2_000_000_000L)return 0;
        double hz=frames*1_000_000_000.0/interval;
        start=t;frames=0;
        if(supports120&&hz>=56&&hz<=64){
            fast=0;
            if(++slow>=2)preferred=120;
        }else{
            slow=0;
            fast=hz>=70?fast+1:0;
            if(!supports120||hz>=90||fast>=2)preferred=144;
        }
        return hz;
    }
}
