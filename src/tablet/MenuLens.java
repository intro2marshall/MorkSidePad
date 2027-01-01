package local.padside.touch;

import android.graphics.*;
import android.view.PixelCopy;
import android.view.SurfaceView;
import android.view.View;

// A local, transient magnifier. Copy only the top strip of our own current
// decoder surface once per hold; do not transfer, cache or persist the image.
final class MenuLens extends View {
    private final DisplayActivity screen;
    private final Paint ink=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
    private final RectF box=new RectF(),bitmapBox=new RectF();
    private final Path clip=new Path();
    private Bitmap strip;
    private int height,generation;
    private boolean visible,requested;
    private float x;
    MenuLens(DisplayActivity host){
        super(host);
        screen=host;
        setClickable(false);setFocusable(false);setWillNotDraw(false);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
    }
    private final Runnable reveal=this::fetch;
    void begin(float x,int height){
        hide();this.x=x;this.height=height;
        screen.ui.postDelayed(reveal,115);
    }
    void move(float x,boolean moved){
        this.x=x;
        if(!requested&&moved){screen.ui.removeCallbacks(reveal);fetch();}
        if(visible)postInvalidateOnAnimation();
    }
    void hide(){
        generation++;
        screen.ui.removeCallbacks(reveal);
        strip=null;requested=false;visible=false;invalidate();
    }
    private void fetch(){
        final int token=generation;
        SurfaceView source=screen.canvas;
        int w=source.getWidth();
        if(requested||w<320||w>4096||height<=0||height>180||!screen.showing||
            !screen.foreground||!screen.hasWindowFocus()||!source.getHolder().getSurface().isValid())return;
        requested=true;
        try{
            final Bitmap pixels=Bitmap.createBitmap(w,height,Bitmap.Config.ARGB_8888);
            PixelCopy.request(source,new Rect(0,0,w,height),pixels,code->{
                if(token!=generation||!screen.foreground||!screen.showing)return;
                if(code==PixelCopy.SUCCESS){strip=pixels;visible=true;invalidate();}
            },screen.ui);
        }catch(IllegalArgumentException|IllegalStateException ignored){}
    }
    @Override protected void onDraw(Canvas c){
        if(!visible||strip==null)return;
        float w=getWidth(),scale=w/2880f,zoom=MenuAim.ZOOM;
        float wide=Math.min(w-48*scale,780*scale),high=height*zoom;
        float left=Math.max(24*scale,Math.min(x-wide/2,w-wide-24*scale));
        float top=Math.max(156*scale,height+84*scale);
        float start=Math.max(0,Math.min(x-wide/(2*zoom),w-wide/zoom));
        float pointer=left+(x-start)*zoom;
        float r=28*scale,pad=6*scale;
        box.set(left,top,left+wide,top+high);
        ink.setStyle(Paint.Style.FILL);
        ink.setColor(0xe71a1e27);
        c.drawRoundRect(left-pad,top-20*scale,left+wide+pad,box.bottom+20*scale,r+pad,r+pad,ink);
        clip.reset();clip.addRoundRect(box,r,r,Path.Direction.CW);
        c.save();c.clipPath(clip);
        ink.setColor(Color.WHITE);
        bitmapBox.set(left-start*zoom,top,left+(w-start)*zoom,top+high);
        c.drawBitmap(strip,null,bitmapBox,ink);
        c.restore();
        ink.setStyle(Paint.Style.STROKE);ink.setColor(0x8cffffff);ink.setStrokeWidth(2*scale);
        c.drawRoundRect(box,r,r,ink);
        float marker=Math.max(left+10*scale,Math.min(pointer,box.right-10*scale));
        for(int side=0;side<2;side++){
            float yy=side==0?top:box.bottom,dir=side==0?1:-1;
            clip.reset();clip.moveTo(marker-11*scale,yy-dir*12*scale);
            clip.lineTo(marker+11*scale,yy-dir*12*scale);clip.lineTo(marker,yy+dir*9*scale);clip.close();
            ink.setStyle(Paint.Style.STROKE);ink.setStrokeWidth(3*scale);ink.setColor(0xff073437);c.drawPath(clip,ink);
            ink.setStyle(Paint.Style.FILL);ink.setColor(0xff60f3dd);c.drawPath(clip,ink);
        }
    }
}
