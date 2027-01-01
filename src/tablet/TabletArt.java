package local.padside.touch;

import android.content.Context;
import android.graphics.*;
import android.view.View;

/** Resolution-independent original device artwork shared by the Android screens. */
final class TabletArt extends View {
    enum Kind { MARK, LAPTOP_BLUE, LAPTOP_VIOLET, CAST, SETTINGS, ADD, MORE, NEXT, CHECK, BACK }
    private final Paint pen=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path=new Path();
    private final Kind kind;
    private final int color;
    private final LinearGradient[] gradients=new LinearGradient[8];
    private static final int[][] BLUE={
        {0xff080f35,0xff283ea3,0xff31c9fb},
        {0xff045bea,0xff55dcff,0xff6e99ff,0xff2242b6},
        {0xff142d91,0xff0861f2,0xff53cfee,0xff142998},
        {0xff0c1552,0xff1d45c9,0xff65eafa,0xff4293ed},
        {0xff89caff,0xff145cd4,0xff0c2082,0xff253db7},
        {0xff07144c,0xff0d329f,0xff1f80fd,0xff6ae1ef},
        {0xff1340af,0xff2f87fd,0xff88f2fc},
        {0xff021550,0xff113da7,0xff4dd8ef}
    };
    private static final int[][] VIOLET={
        {0xff15143a,0xff6650af,0xffffab96},
        {0xff2e3aa6,0xff9181ff,0xffe3a2d4,0xffed7461},
        {0xff30217d,0xff424cc3,0xffcc80e4,0xffff926d},
        {0xff232165,0xff6343bd,0xfffcc4ed,0xffda6e98},
        {0xffefb6f5,0xff9e54c2,0xff3a359d,0xff6557bd},
        {0xff150e53,0xff342674,0xff8742cc,0xffffa1b3},
        {0xff5744b0,0xff9162dc,0xffffb498},
        {0xff271165,0xff6844b2,0xffff8ac1}
    };
    private static final float[][] WAVES={
        {6,79,-10,93,103,15}, {31,135,17,84,153,-8}, {72,80,143,126,26,3},
        {114,116,90,82,18,14}, {125,110,73,142,-8,27}, {141,108,67,137,104,65}, {153,95,101,112,143,83}
    };
    private final LinearGradient[] second=new LinearGradient[8];
    TabletArt(Context owner, Kind kind, int tint) {
        super(owner);
        this.kind=kind;
        this.color=tint;
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        setSaveEnabled(false);
        if(kind==Kind.MARK||kind==Kind.LAPTOP_BLUE||kind==Kind.LAPTOP_VIOLET) {
            palette(gradients,kind==Kind.LAPTOP_BLUE?BLUE:VIOLET);
            if(kind==Kind.MARK) palette(second,BLUE);
        }
    }
    private static void palette(LinearGradient[] list,int[][] colors) {
        int[] angles={-28,34,-17,-38,66,33,-17,-24};
        for(int i=0;i<angles.length;i++) {
            double radians=Math.toRadians(angles[i]);
            float x=(float)Math.cos(radians),y=(float)Math.sin(radians);
            float radius=100*Math.abs(x)+62.5f*Math.abs(y);
            list[i]=new LinearGradient(100-radius*x,62.5f-radius*y,100+radius*x,62.5f+radius*y,colors[i],null,Shader.TileMode.CLAMP);
        }
    }
    private void fill(int value) { pen.setShader(null);pen.setColor(value);pen.setStyle(Paint.Style.FILL); }
    private void stroke(int value,float width) {
        fill(value);pen.setStyle(Paint.Style.STROKE);pen.setStrokeCap(Paint.Cap.ROUND);
        pen.setStrokeJoin(Paint.Join.ROUND);pen.setStrokeWidth(width);
    }
    private void box(Canvas c,float x,float y,float w,float h,float r,int value) {
        fill(value);c.drawRoundRect(x,y,x+w,y+h,r,r,pen);
    }
    private void wallpaper(Canvas c,float x,float y,float w,float h,float radius,LinearGradient[] colors) {
        c.save();
        c.translate(x,y);
        path.reset();path.addRoundRect(0,0,w,h,radius,radius,Path.Direction.CW);c.clipPath(path);
        c.scale(w/200f,h/125f);
        fill(Color.WHITE);
        pen.setShader(colors[0]);c.drawRect(0,0,200,125,pen);
        for(int i=0;i<WAVES.length;i++){
            float[] edge=WAVES[i];
            path.reset();path.moveTo(-1,edge[0]);path.cubicTo(edge[1],edge[2],edge[3],edge[4],201,edge[5]);
            path.lineTo(201,150);path.lineTo(-1,150);path.close();pen.setShader(colors[i+1]);c.drawPath(path,pen);
        }
        pen.setShader(null);
        c.restore();
    }
    private void laptop(Canvas c,float width) {
        c.save();c.scale(width/260f,width/260f);
        box(c,15,0,230,151,9,0xff0a0a0d);
        stroke(0xff96949e,1.5f);c.drawRoundRect(15,0,245,151,9,9,pen);
        wallpaper(c,20,5,220,141,5,gradients);
        box(c,115,3,30,6,2,0xff090909);
        box(c,0,149,260,5,2,0xffacb1c2);
        box(c,3,152,254,3,2,0xff7a8190);
        box(c,110,149,40,2,1,0xff7c8390);
        c.restore();
    }
    private void mark(Canvas c) {
        laptop(c,54);
        c.save();c.translate(34,11);c.scale(37f/210,37f/210);
        box(c,0,0,210,135,11.5f,0xff090a0c);
        stroke(0xff858c9b,1.5f);c.drawRoundRect(0,0,210,135,11.5f,11.5f,pen);
        wallpaper(c,5.5f,5.5f,199,124,7,second);fill(0xff414563);c.drawCircle(105,2.9f,1,pen);c.restore();
    }
    private void glyph(Canvas c) {
        stroke(color,2f);path.reset();
        switch(kind) {
            case SETTINGS:
                for(int i=0;i<8;i++){
                    for(int j=0;j<4;j++){
                        float radius=j==0||j==3?7.8f:10.5f;
                        double angle=Math.toRadians(i*45+j*9-13.5);
                        float x=12+radius*(float)Math.sin(angle),y=12-radius*(float)Math.cos(angle);
                        if(i==0&&j==0) path.moveTo(x,y);else path.lineTo(x,y);
                    }
                }
                path.close();c.drawPath(path,pen);c.drawCircle(12,12,3,pen);break;
            case NEXT:
            case BACK:
                if(kind==Kind.BACK)c.rotate(180,12,12);
                path.moveTo(9,5);path.lineTo(16,12);path.lineTo(9,19);c.drawPath(path,pen);break;
            case ADD:
                c.drawLine(5,12,19,12,pen);c.drawLine(12,5,12,19,pen);break;
            case MORE:
                fill(color);for(int x=5;x<=19;x+=7)c.drawCircle(x,12,2,pen);break;
            case CHECK:
                path.moveTo(4,12);path.lineTo(10,18);path.lineTo(20,6);c.drawPath(path,pen);break;
            case CAST:
                stroke(color,1.8f);
                path.moveTo(7,17);path.lineTo(3,17);path.quadTo(1,17,1,15);
                path.lineTo(1,5);path.quadTo(1,3,3,3);path.lineTo(21,3);
                path.quadTo(23,3,23,5);path.lineTo(23,15);path.quadTo(23,17,21,17);path.lineTo(17,17);
                c.drawPath(path,pen);fill(color);
                path.reset();path.moveTo(12,13.4f);path.lineTo(19,21.5f);path.lineTo(5,21.5f);path.close();c.drawPath(path,pen);
                break;
            default:break;
        }
    }
    @Override protected void onDraw(Canvas c) {
        boolean laptop=kind==Kind.LAPTOP_BLUE||kind==Kind.LAPTOP_VIOLET;
        float width=kind==Kind.MARK?71:laptop?260:24;
        float height=kind==Kind.MARK?35:laptop?155:24;
        float scale=Math.min(getWidth()/width,getHeight()/height);
        c.save();c.translate((getWidth()-width*scale)/2,(getHeight()-height*scale)/2);
        c.scale(scale,scale);
        if(kind==Kind.MARK) mark(c);else if(laptop) laptop(c,width);else glyph(c);
        c.restore();
    }
}
