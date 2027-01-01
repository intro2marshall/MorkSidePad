package local.padside.touch;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import java.io.*;
import java.nio.charset.StandardCharsets;

// An isolated link diagnostic. No Activity, Bluetooth calls or input injection.
public final class UsbCheck {
    public static void main(String[] args)throws Exception {
        if(args.length!=1||!args[0].matches("[0-9a-f]{32}"))throw new IllegalArgumentException();
        try(LocalSocket channel=new LocalSocket()){
            channel.connect(new LocalSocketAddress("padside_trial_"+args[0],LocalSocketAddress.Namespace.ABSTRACT));
            int uid=channel.getPeerCredentials().getUid();
            if(uid!=0 && uid!=2000)throw new IOException("Not the Android debug bridge");
            channel.setSoTimeout(1400);
            DataInputStream in=new DataInputStream(channel.getInputStream());OutputStream out=channel.getOutputStream();
            out.write(("PS23"+args[0]).getBytes(StandardCharsets.US_ASCII));
            int remember=0;
            for(int word:new int[]{0,4,2,2,3}){
                int expected=word==0?192:word==2&&remember++==1?130:word;
                if(in.read()!=expected)throw new IOException("unexpected phase");
                if((expected&128)!=0){
                    if(in.readUnsignedShort()!=2786||in.readUnsignedShort()!=1742||
                       in.readUnsignedByte()!=62||in.readUnsignedByte()!=(word==0?4:13))throw new IOException("layout");
                }
                if(word==0)for(int i=0;i<32;i++)if(in.read()!=i)throw new IOException("peer");
                if(word!=3)out.write((word<<4)|3);
            }
        }
        System.out.println("PASS Android LocalSocket over USB, ADB peer and handshake stages");
    }
}
