package android.content;

/** In-memory test fixture only, never compiled into the tablet app. */
public final class Context {
    public static final int MODE_PRIVATE=0;
    public final SharedPreferences prefs=new SharedPreferences();
    public SharedPreferences getSharedPreferences(String name,int mode) {
        if(!name.equals("padside.wifi.v1") || mode!=MODE_PRIVATE)throw new AssertionError();
        return prefs;
    }
}
