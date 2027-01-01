package local.padside.touch;

import android.app.admin.DeviceAdminInfo;
import android.app.admin.DeviceAdminReceiver;
import android.app.admin.DevicePolicyManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;

// Optional, user-granted force-lock policy. Granting the system permission
// alone never turns on the per-session behavior.
public final class PadScreenAdmin extends DeviceAdminReceiver {
    private static final String LOCK="lockAfterCast";
    static ComponentName component(Context c){return new ComponentName(c,PadScreenAdmin.class);}
    static boolean active(Context c){
        try{
            DevicePolicyManager policy=c.getSystemService(DevicePolicyManager.class);
            ComponentName name=component(c);
            return policy!=null&&policy.isAdminActive(name)&&policy.hasGrantedPolicy(name,DeviceAdminInfo.USES_POLICY_FORCE_LOCK);
        }catch(RuntimeException unavailable){return false;}
    }
    static boolean enabled(Context c){
        return AirStandby.dark(c)&&AirStandby.prefs(c).getBoolean(LOCK,false)&&active(c);
    }
    static void set(Context c,boolean on){
        AirStandby.prefs(c).edit().putBoolean(LOCK,on&&AirStandby.enabled(c)&&AirStandby.dark(c)&&active(c)).apply();
    }
    @Override public void onDisabled(Context c,Intent intent){set(c,false);}
    static void lock(AirActivity page,AirSession session){
        if(!page.canReturnToSleep()||!AirStandby.enabled(page)||!enabled(page)||!AirStandby.unlocked(page)||
           !session.endedOnWifi()||!AirStandby.foregroundPair(page))return;
        try{
            page.getSystemService(DevicePolicyManager.class).lockNow();
        }catch(RuntimeException unavailable){/* The normal system display timeout applies. */}
    }
}
