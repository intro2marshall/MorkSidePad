package local.padside.touch;

// Coordinates in the SurfaceView, before the HiDPI/HID conversion. A small
// dead zone absorbs finger roll. Horizontal motion outside it pans at 1:2.5.
final class MenuAim {
    static final float ZOOM=2.5f;
    private int w,bar,slop;
    private float origin,aim;
    private boolean active,moved;
    boolean start(float x,float y,int width,int height,int menu){
        cancel();
        if(width<=0||height<=0||menu<=0||menu>height/10 || !Float.isFinite(x)||!Float.isFinite(y)
            ||x<0||x>=width||y<0||y>=menu)return false;
        w=width;bar=menu;origin=aim=x;active=true;
        slop=Math.max(3,Math.round(width*.0035f));
        return true;
    }
    boolean move(float x,float y,boolean lifting){
        if(!active||!Float.isFinite(x)||!Float.isFinite(y)||x<0||x>=w||y<0||y>bar*2.35f){
            cancel();return false;
        }
        // Do not jump to a different icon from the last sample on finger-up.
        if(!lifting){
            float delta=x-origin;
            if(Math.abs(delta)>slop)moved=true;
            if(moved){
                delta=Math.copySign(Math.max(0,Math.abs(delta)-slop),delta);
                aim=Math.min(w-1,Math.max(0,origin+delta/ZOOM));
            }
        }
        return true;
    }
    boolean active(){return active;}
    boolean moved(){return moved;}
    float x(){return aim;}
    float y(){return bar*0.5f;}
    void cancel(){active=false;moved=false;}
}
