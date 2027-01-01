package local.padside.touch;

import java.util.Arrays;

// One in-process invitation per stream. Neither the notification nor the
// Activity intent can reconstruct a session that has ended or been replaced.
final class AirInvite {
    static final long WINDOW=25_000L;
    private long id,began;
    private byte[] pair;
    boolean pending(){return id!=0;}
    boolean begin(long key,long now,byte[] current){
        if(pending()||key==0||current==null||current.length!=65||current[0]!=4)return false;
        id=key;began=now;pair=current.clone();
        return true;
    }
    boolean matches(long key,long now,byte[] current){
        return pending()&&id==key&&now>=began&&now-began<WINDOW&&Arrays.equals(pair,current);
    }
    boolean accept(long key,long now,byte[] current,boolean available,boolean trusted){
        if(!available||!trusted||!matches(key,now,current))return false;
        clear();
        return true;
    }
    void clear(){id=0;pair=null;began=0;}
}
