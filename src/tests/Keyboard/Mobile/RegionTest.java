package local.padside.touch;

public final class RegionTest {
    private static void check(boolean pass){
        if(!pass)throw new AssertionError();
    }
    public static void main(String[] args){
        KeyboardRegion area=new KeyboardRegion();
        KeyboardRegion.Gesture route=new KeyboardRegion.Gesture();
        check(area.at(30000,0)==0);
        area.set(15,24576,65534,10);
        check(area.at(24575,10)==0 && area.at(24576,10)==15);
        check(area.at(65534,10)==15 && area.at(65535,10)==0);
        check(route.route(true,false,area.at(30000,20))==15);
        area.set(0,0,0,30);
        check(route.route(false,false,0)==15);
        check(route.route(false,true,0)==15);
        check(route.route(false,true,0)==0);
        check(route.route(true,false,area.at(30000,40))==0);
        area.set(27,2729,36100,55);
        check(route.route(false,true,area.at(32000,60))==0);
        check(area.at(32000,55+KeyboardRegion.TTL_MS-1)==27);
        check(area.at(32000,55+KeyboardRegion.TTL_MS)==0);
        area.set(28,2729,36100,6000);
        check(route.route(true,false,area.at(32000,6020))==28);
        area.set(29,2729,36100,6040);
        check(route.route(false,true,area.at(32000,6050))==28);
        check(route.route(true,true,area.at(32000,6060))==29);
        for(int[] pair:new int[][]{{0,65535},{1,3},{-1,31000},{34000,65536}}){
            area.set(55,pair[0],pair[1],8000);check(area.at(30000,8010)==0);
        }
        System.out.println("PASS USB keyboard region, edges, drag, release, expiry, old gesture, invalid ranges");
    }
}
