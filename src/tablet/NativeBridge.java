package local.padside.touch;

import io.github.seancheung.airplayer.bridge.RaopCallbackHandler;

// Screen-only adapter for the verified AirPlayer library. Client
// authentication is always enabled. See airplay/native/Receiver.cpp.
final class NativeBridge {
    static {System.loadLibrary("airplay_native");System.loadLibrary("padside_air");}
    static final NativeBridge INSTANCE=new NativeBridge();
    private NativeBridge(){}
    native long nativeInit(RaopCallbackHandler callback,byte[] hwAddr,String name,String keyFile,
                           int width,int height,int fps);
    native int nativeStart(long handle,int port);
    native void nativeStop(long handle);
    native void nativeDestroy(long handle);
    native String[] nativeRecords(long handle,boolean audio);
    native String nativeGetRaopServiceName(long handle);
}
