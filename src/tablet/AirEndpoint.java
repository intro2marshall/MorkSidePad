package local.padside.touch;

import android.net.Network;
import android.os.ParcelFileDescriptor;
import android.system.Os;
import java.io.File;
import java.io.FileDescriptor;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.SocketAddress;

// The JNI callback has no sender parameter. Resolve only connected control
// sockets in the dedicated :airplay process, using their public socket metadata.
// No packet inspection, LAN discovery of clients or address logging.
final class AirEndpoint {
    private static InetAddress unicast(SocketAddress socket){
        if(!(socket instanceof InetSocketAddress))return null;
        InetAddress ip=((InetSocketAddress)socket).getAddress();
        if(ip==null||ip.isAnyLocalAddress()||ip.isLoopbackAddress()||ip.isMulticastAddress())return null;
        return ip;
    }
    private static final class Scan {
        AirContinuity.Route only;
        boolean listener,uncertain;
    }
    static AirContinuity.Route current(Network network,int port){
        Scan result=scan(network,port);
        return result==null?null:result.only;
    }
    // A failed lookup or ambiguous active routes also return null from
    // current(). Only affirmative evidence of a listener alone permits sleep.
    static boolean absent(Network network,int port){
        Scan result=scan(network,port);
        return result!=null&&result.listener&&!result.uncertain&&result.only==null;
    }
    private static Scan scan(Network network,int port){
        if(network==null||port<=0)return null;
        Scan result=new Scan();
        try{
            String[] files=new File("/proc/self/fd").list();
            if(files==null)return null;
            for(String name:files){
                try{
                    if(!Os.readlink("/proc/self/fd/"+name).startsWith("socket:["))continue;
                    try(ParcelFileDescriptor copy=ParcelFileDescriptor.fromFd(Integer.parseInt(name))){
                        FileDescriptor fd=copy.getFileDescriptor();
                        SocketAddress local=Os.getsockname(fd);
                        if(!(local instanceof InetSocketAddress)||((InetSocketAddress)local).getPort()!=port)continue;
                        if(((InetSocketAddress)local).getAddress().isAnyLocalAddress()){
                            result.listener=true;continue;
                        }
                        InetAddress here=unicast(local);
                        if(here==null){result.uncertain=true;continue;}
                        InetAddress sender=unicast(Os.getpeername(fd));
                        if(sender==null)return null;
                        AirContinuity.Route next=new AirContinuity.Route(network.getNetworkHandle(),here,sender);
                        if(!next.valid()||(result.only!=null&&!result.only.same(next)))return null;
                        result.only=next;
                    }
                }catch(android.system.ErrnoException e){
                    if(e.errno!=android.system.OsConstants.ENOENT)result.uncertain=true;
                }catch(java.io.IOException|NumberFormatException gone){result.uncertain=true;}
            }
        }catch(RuntimeException unavailable){return null;}
        return result;
    }
}
