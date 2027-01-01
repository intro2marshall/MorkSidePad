package local.padside.touch;
import static local.padside.touch.LanVideoWatch.Action.*;

public final class Check {
    static void expect(boolean value) {
        if(!value)throw new AssertionError();
    }
    public static void main(String[] args){
        FingerTap tap=new FingerTap();
        expect(!tap.up(true,1,0,0,10));
        tap.down(true,100,3,4);
        expect(tap.up(true,455,9,12,10));
        expect(!tap.up(true,455,9,12,10));
        tap.down(true,300,0,0);
        expect(!tap.up(true,656,0,0,10));
        tap.down(false,200,0,0);
        expect(!tap.up(true,210,0,0,10));
        tap.down(true,200,0,0);
        tap.move(false,210,0,0,10);
        expect(!tap.up(true,211,0,0,10));
        tap.down(true,200,0,0);
        tap.move(true,250,11,1,10);
        expect(!tap.up(true,280,0,0,10));
        tap.down(true,200,0,0);
        tap.cancel();
        expect(!tap.up(true,280,0,0,10));
        tap.down(true,200,0,0);
        expect(!tap.up(true,180,0,0,10));
        System.out.println("PASS finger taps, mouse exclusion, drag and cancel, timeout, no duplicate up");
        expect(LanFlow.band(2412)==24&&LanFlow.band(2484)==24&&LanFlow.band(5240)==50);
        expect(LanFlow.band(5955)==60&&LanFlow.band(-1)==0&&LanFlow.band(0)==0);
        LanFlow f=new LanFlow();
        long stamp=12_000_000;
        expect(!f.observe(stamp,stamp+150)&&f.pending()<0);
        expect(f.observe(LanFlow.CAPABILITY,stamp)&&f.refreshDue(stamp));
        expect(!f.observe(LanFlow.CAPABILITY,stamp));
        f.sample(2462,stamp);
        expect(f.pending()==(24<<8));f.sent();
        expect(!f.refreshDue(stamp+14_999_999)&&f.refreshDue(stamp+15_000_000));
        expect(!f.observe(stamp+1,stamp)&&!f.observe(1,stamp));
        for(int i=0;i<2;i++){
            stamp+=650_000;expect(f.observe(stamp,stamp+240_000)&&f.pending()<0);
        }
        expect(!f.observe(stamp,stamp+240_000));
        stamp+=650_000;expect(f.observe(stamp,stamp+240_000)&&f.pending()==(24<<8|1));f.sent();
        for(int i=0;i<2;i++){stamp+=650_000;f.observe(stamp,stamp+410_000);}
        expect(f.pending()==(24<<8|2));f.sent();
        for(int step=1;step>=0;step--){
            for(int i=0;i<9;i++){stamp+=650_000;f.observe(stamp,stamp+60_000);expect(f.pending()<0);}
            stamp+=650_000;f.observe(stamp,stamp+60_000);expect(f.pending()==(24<<8|step));f.sent();
        }
        f.sample(5240,stamp);expect(f.pending()==(50<<8));f.sent();expect(f.pending()<0);
        System.out.println("PASS opt-in radio reports, unknown frequency, stale echo exclusion, congestion and gradual recovery");
        LanVideoWatch tracker=new LanVideoWatch();
        expect(tracker.check(1_000_000)==NONE);
        tracker.queued(100,20);
        tracker.queued(101,300);
        expect(tracker.check(1069)==NONE);
        expect(tracker.check(1070)==REFRESH);
        tracker.queued(105,1200);
        expect(tracker.check(3619)==NONE);
        expect(tracker.check(3620)==RECONNECT);
        tracker.presented(105,3700);
        expect(tracker.check(1_000_000)==NONE);
        tracker.queued(106,4200);
        tracker.queued(108,4700);
        tracker.presented(106,5000);
        tracker.presented(105,5800);
        expect(tracker.check(6049)==NONE && tracker.check(6050)==REFRESH);
        tracker.presented(108,7010);
        tracker.queued(107,7445);
        expect(tracker.check(1_000_000)==NONE);
        for(int i=1;i<9000;i++){
            tracker.queued(200+i,i*16);
            tracker.presented(200+i-1,i*16+2);
            expect(tracker.check(i*16+4)==NONE);
        }
        System.out.println("PASS video watchdog, no timeout on idle desktop, one refresh then reconnect, presentation recovery");
    }
}
