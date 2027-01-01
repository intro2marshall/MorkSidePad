package local.padside.touch;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.Process;

// The main process is the sole owner of wireless pairing preferences. The
// receiver reads the current public point afresh, without a disk mirror.
public final class AirPairProvider extends ContentProvider {
    static final Uri URI=Uri.parse("content://local.padside.touch.airpair");
    private static final String CURRENT="current", POINT="point", AIR_STARTED="airStarted";

    static byte[] current(Context context){
        try{
            Bundle result=context.getContentResolver().call(URI,CURRENT,null,null);
            byte[] raw=result==null?null:result.getByteArray(POINT);
            return raw!=null&&raw.length==65&&raw[0]==4?raw:null;
        }catch(RuntimeException unavailable){return null;}
    }
    static void changed(Context context){
        context.getContentResolver().notifyChange(URI,null,0);
    }
    static void airStarted(Context context){
        try{context.getContentResolver().call(URI,AIR_STARTED,null,null);}
        catch(RuntimeException unavailable){}
    }
    @Override public boolean onCreate(){return true;}
    @Override public Bundle call(String method,String arg,Bundle extras){
        if(Binder.getCallingUid()!=Process.myUid())return null;
        if(AIR_STARTED.equals(method)){DisplayActivity.airPlayStarted();return null;}
        if(!CURRENT.equals(method))return null;
        try{
            byte[] raw=LanEndpoint.pairedMac(getContext());
            if(raw==null||DisplayActivity.displayBusy())return null;
            LanProtocol.publicKey(raw);
            Bundle result=new Bundle();
            result.putByteArray(POINT,raw);
            return result;
        }catch(java.security.GeneralSecurityException|RuntimeException invalid){return null;}
    }
    @Override public String getType(Uri uri){return null;}
    @Override public Cursor query(Uri uri,String[] columns,String where,String[] args,String sort){return null;}
    @Override public Uri insert(Uri uri,ContentValues values){return null;}
    @Override public int update(Uri uri,ContentValues values,String where,String[] args){return 0;}
    @Override public int delete(Uri uri,String where,String[] args){return 0;}
}
