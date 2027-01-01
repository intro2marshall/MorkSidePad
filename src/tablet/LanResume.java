package local.padside.touch;

import java.security.MessageDigest;

/** A single-use handoff. Only the generation is read outside the UI thread. */
final class LanResume {
    static final long WINDOW=60_000;
    private volatile Object generation=new Object();
    private byte[] id;
    private long expires;

    Object generation(){return generation;}
    boolean remember(Object source,byte[] value){
        if(source!=generation || id!=null || value==null || value.length!=16 ||
           MessageDigest.isEqual(value,new byte[16]))return false;
        id=value.clone();
        return true;
    }
    boolean pending(){return id!=null;}
    boolean started(){return expires!=0;}
    boolean expired(long now){return started() && now>=expires;}
    String publish(long now){
        if(!pending() || expired(now))return null;
        if(!started())expires=now+WINDOW;
        return LanProtocol.resumeService(id);
    }
    boolean matches(byte[] value,long now){
        return started() && !expired(now) && MessageDigest.isEqual(id,value);
    }
    void clear(){
        generation=new Object();
        id=null;
        expires=0;
    }
}
