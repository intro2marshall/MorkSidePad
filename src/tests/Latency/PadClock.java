package local.padside.touch;
import java.io.*;

// Temporary adb shell clock echo. No application or input access.
public final class PadClock {
    public static void main(String[] args)throws Exception {
        DataOutputStream out = new DataOutputStream(System.out);
        for (int i=0;i<300&&System.in.read()==80;i++) {
            out.writeLong(System.nanoTime());
            out.flush();
        }
    }
}
