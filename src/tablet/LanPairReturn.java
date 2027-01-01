package local.padside.touch;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Arrays;

/**
 * Two one-use nonces are delivered on the current authenticated Wi-Fi stream.
 * USB must prove it reaches that exact stream in both directions. A route name
 * in the shell command is public and carries no authority to switch displays.
 */
final class LanPairReturn {
    private static final SecureRandom RANDOM=new SecureRandom();
    private static final int TTL=20_000;
    final String route;
    final long until;
    private final byte[] first=new byte[16],second=new byte[16];
    private boolean used;

    LanPairReturn(String route,long now){
        if(!validRoute(route))throw new IllegalArgumentException();
        this.route=route;
        until=now+TTL;
        do{RANDOM.nextBytes(first);}while(Arrays.equals(first,new byte[16]));
        do{RANDOM.nextBytes(second);}while(Arrays.equals(second,new byte[16])||Arrays.equals(first,second));
    }
    static boolean validRoute(String route){
        return route!=null && route.length()==32 && route.matches("[a-f0-9]{32}");
    }
    byte[] wifi(){
        ByteBuffer frame=ByteBuffer.allocate(53).put((byte)0x11).putInt(48);
        for(int i=0;i<route.length();i+=2)frame.put((byte)Integer.parseInt(route.substring(i,i+2),16));
        return frame.put(first).put(second).array();
    }
    byte[] greeting(){
        return ByteBuffer.allocate(52).put(("MSR1"+route).getBytes(StandardCharsets.US_ASCII)).put(first).array();
    }
    static final class Command {
        final int port,rate;
        Command(int port,int rate){this.port=port;this.rate=rate;}
    }
    synchronized Command consume(byte[] request,long now){
        if(used)return null;
        used=true;
        if(now>=until || request==null || request.length!=23)return null;
        ByteBuffer body=ByteBuffer.wrap(request);
        if(body.getInt()!=0x55534231)return null; // USB1
        byte[] proof=new byte[16];
        body.get(proof);
        if(!MessageDigest.isEqual(second,proof))return null;
        int port=body.getShort()&65535,rate=body.get()&255;
        if(port<=1024 || (rate!=0 && (rate<30 || rate>144)))return null;
        return new Command(port,rate);
    }
}
