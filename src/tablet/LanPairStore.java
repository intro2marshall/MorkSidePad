package local.padside.touch;

import android.content.Context;
import android.content.SharedPreferences;
import java.io.IOException;
import java.util.Collections;
import java.util.function.Predicate;

/** A single writer in the main process. AirPlay reads through AirPairProvider. */
final class LanPairStore {
    private static final String PREFS="padside.wifi.v1", PEER="peer", PORT="listenPort", HISTORY="knownComputersV2";
    private static final Object LOCK=new Object();
    private static long revision,pending;
    private static LanPairHosts priorSelection;
    private final SharedPreferences prefs;
    LanPairStore(Context context){
        prefs=context.getSharedPreferences(PREFS,Context.MODE_PRIVATE);
    }
    private LanPairHosts load(){
        return new LanPairHosts(prefs.getStringSet(HISTORY,Collections.emptySet()),prefs.getString(PEER,null));
    }
    private boolean write(LanPairHosts hosts,int port){
        SharedPreferences.Editor edit=prefs.edit().putStringSet(HISTORY,hosts.records());
        String selected=hosts.selectedKey();
        if(selected!=null)edit.putString(PEER,selected);else edit.remove(PEER);
        if(port!=0)edit.putInt(PORT,port);else edit.remove(PORT);
        return edit.commit();
    }
    int port(){return prefs.getInt(PORT,LanProtocol.DEFAULT_PORT);}
    boolean paired(){synchronized(LOCK){return pending==0 && prefs.contains(PEER);}}
    byte[] selected(){
        synchronized(LOCK){
            return pending==0?LanPairHosts.decode(prefs.getString(PEER,null)):null;
        }
    }
    LanPairHosts snapshot(){
        synchronized(LOCK){return priorSelection==null?load():priorSelection;}
    }
    boolean edit(Predicate<LanPairHosts> change){
        synchronized(LOCK){
            if(pending!=0)return false;
            LanPairHosts old=load(),hosts=load();
            if(!change.test(hosts))return false;
            int port=prefs.getInt(PORT,0);
            revision++;
            if(write(hosts,hosts.records().isEmpty()?0:port))return true;
            // commit() can update the in-memory value even on an I/O error.
            write(old,port);
            return false;
        }
    }
    interface Check{void run()throws IOException;}
    // The old selection stays untouched until signature/USB validation and
    // any required on-device consent. No network I/O is performed under LOCK.
    boolean remember(byte[] point,int port,boolean pairing,int family,Check active,Check reply)throws IOException{
        long ticket;
        boolean switched;
        LanPairHosts old;
        int oldPort;
        synchronized(LOCK){
            active.run();
            if(pending!=0)throw new IOException();
            old=load();
            oldPort=prefs.getInt(PORT,0);
            switched=!LanPairHosts.encode(point).equals(old.selectedKey());
            if(switched && !pairing)throw new IOException();
            if(!switched && !pairing && oldPort==port && prefs.contains(HISTORY))return false;
            LanPairHosts next=load();
            if(!next.remember(point,family))throw new IOException();
            ticket=++revision;
            if(switched){pending=ticket;priorSelection=old;}
            if(!write(next,port)){
                write(old,oldPort);
                pending=0;priorSelection=null;revision++;
                throw new IOException();
            }
        }
        boolean sent=false;
        try{
            active.run();
            reply.run();
            sent=true;
            return switched;
        }finally{
            synchronized(LOCK){
                if(pending==ticket){pending=0;priorSelection=null;}
                if(!sent && revision==ticket){
                    write(old,oldPort);
                    revision++;
                }
            }
        }
    }
}
