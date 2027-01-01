package local.padside.touch;
import java.util.Random;

public final class StrokeTests {
    static int checks;
    static void require(boolean value,String label){
        checks++;if(!value)throw new AssertionError(label);
    }
    static final Random rng=new Random(2130);
    static class Hand {
        final TabletStroke s=new TabletStroke();
        final int[] ids={7,2,4,13,21};
        final float[] xx={1050,1310,1610,1430,1830},yy={889,703,847,1150,1120};
        final int n;
        Hand(int count){
            n=count;s.begin(10,2880,1800,n==5);s.join(3,30,ids,xx,yy);
            if(count>=4)s.join(4,48,ids,xx,yy);
            if(count==5)s.join(5,55,ids,xx,yy);
        }
        void frame(float dx,float dy,float zoom,int t,boolean lift){
            float[] x=new float[n],y=new float[n];int[] keys=new int[n];
            int offset=rng.nextInt(n);
            for(int i=0;i<n;i++){
                int k=(i+offset)%n;
                x[i]=s.x()+(xx[k]-s.x())*zoom+dx+rng.nextFloat()*6-3;
                y[i]=s.y()+(yy[k]-s.y())*zoom+dy+rng.nextFloat()*6-3;
                keys[i]=ids[k];
            }
            s.move(n,t,keys,x,y,lift);
        }
        void should(int expected,float dx,float dy,float zoom){
            int frames=8+rng.nextInt(16);
            for(int i=1;i<=frames;i++){
                float f=(float)i/frames;
                frame(f*dx,f*dy,1+f*(zoom-1),50+i*10,i==frames);
            }
            int t=50+frames*10;
            s.move(2,t+5,ids,xx,yy,true);
            int got=s.finish(t+45);
            require(expected==got,"expected "+expected+" got "+got+" for "+n);
            require(s.finish(t+50)==0,"delivered twice");
        }
    }
    public static void main(String[] args){
        for(int n=3;n<=4;n++)for(int i=0;i<75;i++){
            float d=160+rng.nextInt(430),a=rng.nextInt(75)-38;
            new Hand(n).should(1,a,-d,1);
            new Hand(n).should(2,a,d,1);
            new Hand(n).should(3,-d,a,1);
            new Hand(n).should(4,d,a,1);
            new Hand(n).should(5,a,0,.52f);
            new Hand(n).should(6,0,a,1.55f);
            new Hand(n).should(0,d,d,1);
            new Hand(n).should(0,a,0,1);
        }
        Hand h=new Hand(4);
        h.frame(25,25,.42f,233,false);h.frame(24,25,.42f,655,true);
        require(h.s.finish(759)==7,"four pinch hold");
        h=new Hand(4);h.frame(25,25,.7f,140,false);h.frame(25,25,.42f,575,true);
        require(h.s.finish(602)==5,"slow squeeze is not a pause");
        h=new Hand(3);h.frame(0,0,.42f,202,false);h.frame(0,0,.42f,696,true);
        require(h.s.finish(740)==5,"three hold remains copy");
        h=new Hand(3);h.frame(0,241,1,280,true);h.s.cancel();
        require(h.s.finish(334)==0,"cancel after first lift");
        h=new Hand(3);h.frame(0,241,1,280,false);
        require(h.s.finish(304)==0,"missing first lift");
        h=new Hand(3);h.s.join(4,500,h.ids,h.xx,h.yy);h.should(0,401,0,1);
        h=new Hand(4);h.s.join(5,71,h.ids,h.xx,h.yy);h.should(0,401,0,1);
        h=new Hand(3);h.ids[1]=h.ids[0];h.should(0,0,363,1);
        h=new Hand(4);h.ids[2]=23;h.should(0,351,0,1);
        h=new Hand(3);h.frame(221,0,1,171,true);
        require(h.s.finish(1730)==0,"stale tail");
        h=new Hand(3);h.frame(221,0,1,171,false);h.s.join(4,175,h.ids,h.xx,h.yy);
        require(h.s.invalid(),"fourth after committed three");
        h=new Hand(4);h.frame(221,0,1,171,false);h.frame(24,10,1,280,true);
        require(h.s.finish(296)==0,"rollback");
        h=new Hand(3);
        h.frame(1,0,1,115,true);
        require(h.s.finish(135)==0,"single tap ignored");
        h.s.begin(260,2880,1800);h.s.join(3,295,h.ids,h.xx,h.yy);
        h.frame(0,2,1,343,true);
        require(h.s.finish(350)==8,"double tap");
        h.s.begin(410,2880,1800);h.s.join(3,451,h.ids,h.xx,h.yy);
        h.frame(0,2,1,503,true);
        require(h.s.finish(519)==0,"cannot repeat twice");
        h.s.breakPair();
        h.s.begin(630,2880,1800);h.s.join(3,646,h.ids,h.xx,h.yy);
        h.frame(1,2,1,712,true);
        require(h.s.finish(720)==0,"cancel resets pair");
        for(int i=0;i<75;i++){
            float d=170+rng.nextInt(420),a=rng.nextInt(64)-32;
            new Hand(5).should(3,-d,a,1);
            new Hand(5).should(4,d,a,1);
            new Hand(5).should(1,a,-d,1);
            new Hand(5).should(0,a,d,1);
            new Hand(5).should(0,d,-d,1);
            new Hand(5).should(0,a,0,.53f);
            new Hand(5).should(0,0,a,1.64f);
        }
        h=new Hand(5);h.s.join(6,65,h.ids,h.xx,h.yy);h.should(0,402,0,1);
        h=new Hand(5);h.ids[4]=h.ids[2];h.should(0,280,0,1);
        h=new Hand(5);h.s.begin(10,2880,1800,true);
        h.s.join(3,30,h.ids,h.xx,h.yy);h.s.join(4,40,h.ids,h.xx,h.yy);
        h.ids[2]=22;h.s.join(5,60,h.ids,h.xx,h.yy);
        require(h.s.invalid(),"changed pointer during fifth join");
        h=new Hand(5);h.s.begin(10,2880,1800,true);
        h.s.join(3,30,h.ids,h.xx,h.yy);h.s.join(4,40,h.ids,h.xx,h.yy);
        h.s.join(5,350,h.ids,h.xx,h.yy);
        require(h.s.invalid(),"late fifth join");
        h=new Hand(5);h.frame(235,0,1,180,true);h.s.cancel();
        require(h.s.finish(205)==0,"five cancelled before final lift");
        System.out.println("PASS "+checks+" gesture geometry, pointer order, timing, interruption and once-only checks");
    }
}
