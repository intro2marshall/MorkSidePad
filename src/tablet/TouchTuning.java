package local.padside.touch;

// Set only by the authorized USB control peer while this display is verified.
// macOS uses the virtual display native backing for absolute HID coordinates.
final class TouchTuning {
    private final int panelWidth,panelHeight;
    final int width,height,menu,pace;
    final boolean feedback,remember,quickScroll;

    // Protocol 1 peers and the legacy calibration suite used only this panel.
    TouchTuning(int width,int height,int menu,int flags){
        this(width,height,menu,flags,2880,1800);
    }
    TouchTuning(int width,int height,int menu,int flags,int panelWidth,int panelHeight){
        if(panelWidth<=panelHeight||panelHeight<320||panelWidth>4096||
                width<640||width>8192||height<360||height>8192||width<=height||width>3*height||
                Math.abs((double)width/height-(double)panelWidth/panelHeight)>=.02||
                menu<0||menu>160||flags<0||flags>30||(flags&3)==3)
            throw new IllegalArgumentException("layout");
        this.panelWidth=panelWidth;this.panelHeight=panelHeight;
        this.width=width;this.height=height;this.menu=menu;pace=flags&3;
        feedback=(flags&4)!=0;remember=(flags&8)!=0;quickScroll=(flags&16)!=0;
    }
    private static int axis(float pixel,int extent,int backing,int surface){
        ContactFrame.scale(pixel,extent);
        float limit=Math.min(1f,(float)backing/surface);
        return Math.min(32767,Math.round((pixel/extent)*limit*32767f));
    }
    int x(float pixel,int extent){return axis(pixel,extent,width,panelWidth);}
    int y(float pixel,int extent){return axis(pixel,extent,height,panelHeight);}
    // The existing protocol encodes bar height in 1/1800ths of the desktop.
    int menuPixels(int canvasHeight){return Math.round(menu*(float)canvasHeight/1800f);}
}
