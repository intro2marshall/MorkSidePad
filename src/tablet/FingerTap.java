package local.padside.touch;

/** A tap must be a complete, stationary, single finger gesture. */
final class FingerTap {
    private boolean possible;
    private long began;
    private float x,y;
    void down(boolean finger,long now,float px,float py) {
        possible=finger;began=now;x=px;y=py;
    }
    void cancel(){possible=false;}
    void move(boolean finger,long now,float px,float py,float slop) {
        float dx=x-px,dy=y-py;
        if(!finger||now<began||now-began>355||!(dx*dx+dy*dy<=slop*slop))cancel();
    }
    boolean up(boolean finger,long now,float px,float py,float slop) {
        move(finger,now,px,py,slop);
        boolean tap=possible;
        cancel();
        return tap;
    }
}
