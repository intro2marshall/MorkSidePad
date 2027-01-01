package local.padside.touch;

// Decide once, before sending ANY HID contact. Switching a live digitizer
// contact to a wheel would also deliver a click or the old inertial tail.
final class ScrollGate {
    static final int START=5,MOVE=6,END=7,CANCEL=8;
    static final int WAIT_MS=35,STILL_MS=18;
    boolean waiting,scrolling,vertical;
    int key;
    long downAt;
    float x,y;
    boolean start(int id,float px,float py,int w,int h,long time) {
        if(w<=h || h<480 || px<w*.022f || px>w*.978f || py<h*.082f || py>h*.914f)return false;
        key=id;x=px;y=py;downAt=time;waiting=true;vertical=false;
        return true;
    }
    boolean classify(int id,float px,float py,int h,long time) {
        if(!waiting)return false;
        if(id!=key || time<downAt || time-downAt>WAIT_MS){waiting=false;return false;}
        float dx=Math.abs(px-x),dy=Math.abs(py-y),threshold=h*(6.5f/1800f);
        if(dy>h*(1.2f/1800f)&&dy>dx)vertical=true;
        if(dy>=threshold && dy>=1.28f*dx){waiting=false;scrolling=true;}
        else if(dx>=threshold || dy>=2*threshold)waiting=false;
        return scrolling;
    }
    void reset(){waiting=false;scrolling=false;vertical=false;}
}
