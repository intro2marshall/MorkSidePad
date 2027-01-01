package local.padside.touch;

import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.Arrays;
import java.util.ArrayList;

// The native receiver still authenticates each stream. Its registration
// callback gives us a digest of the public sender identity, never a secret.
// An unrecognized client must complete the on-screen pairing flow.
final class AirClients {
    private static final int SIZE=32,LIMIT=16,FORMAT=0x41504301;
    private final Path file;
    private final ArrayList<byte[]> known=new ArrayList<>();
    private byte[] sender,original;
    private boolean issued,registered,ambiguous,confirmed,dirty,revoked;

    AirClients(File directory){
        file=new File(directory,"senders-v1.bin").toPath();
        try{
            long length=Files.size(file);
            if(length<4+SIZE||length>4+SIZE*LIMIT||(length-4)%SIZE!=0)return;
            ByteBuffer input=ByteBuffer.wrap(Files.readAllBytes(file));
            if(input.remaining()!=length||input.getInt()!=FORMAT)return;
            while(input.remaining()>0){
                byte[] item=new byte[SIZE];input.get(item);
                if(!valid(item)||contains(item)){known.clear();return;}
                known.add(item);
            }
        }catch(IOException|RuntimeException invalid){known.clear();}
    }
    private static boolean valid(byte[] digest){
        if(digest==null||digest.length!=SIZE)return false;
        for(byte b:digest)if(b!=0)return true;
        return false;
    }
    private boolean contains(byte[] digest){
        for(byte[] d:known)if(Arrays.equals(d,digest))return true;
        return false;
    }
    synchronized boolean hasClients(){return !revoked&&!known.isEmpty();}
    synchronized void challenged(){issued=true;}
    synchronized boolean client(byte[] digest,boolean registration){
        if(revoked||!valid(digest))return false;
        if(!contains(digest)&&!(registration&&issued))return false;
        if(sender!=null&&!Arrays.equals(sender,digest)){ambiguous=true;return false;}
        sender=digest.clone();
        if(registration&&issued)registered=true;
        return !ambiguous;
    }
    // Commit only after the authenticated screen has produced a visible picture.
    synchronized boolean picture(){
        if(revoked||ambiguous||sender==null)return false;
        if(registered&&!contains(sender)){
            if(known.size()>=LIMIT)known.remove(0);
            known.add(sender);dirty=true;
        }
        if(!contains(sender))return false;
        if(original==null)original=sender;
        confirmed=true;
        return dirty;
    }
    // Standby may use only a previously saved sender recognized by the
    // native receiver. A PIN or registration always needs the manual page.
    synchronized boolean recognized(){
        return !revoked&&!ambiguous&&!issued&&!registered&&sender!=null&&contains(sender);
    }
    synchronized boolean sameSender(){
        return confirmed&&!revoked&&!ambiguous&&sender!=null&&Arrays.equals(sender,original);
    }
    synchronized void next(){
        issued=registered=ambiguous=confirmed=false;sender=null;
    }
    synchronized boolean save(){
        if(revoked)return false;
        if(!dirty)return true;
        Path tmp=null;
        try{
            ByteBuffer output=ByteBuffer.allocate(4+SIZE*known.size()).putInt(FORMAT);
            for(byte[] d:known)output.put(d);
            tmp=Files.createTempFile(file.getParent(),"senders-",".tmp");
            Files.write(tmp,output.array());
            Files.move(tmp,file,StandardCopyOption.ATOMIC_MOVE,StandardCopyOption.REPLACE_EXISTING);
            dirty=false;
            return true;
        }catch(IOException|RuntimeException failed){return false;}
        finally{
            if(tmp!=null)try{Files.deleteIfExists(tmp);}catch(IOException|RuntimeException ignored){}
        }
    }
    synchronized boolean forget(){
        revoked=true;dirty=false;known.clear();next();original=null;
        try{Files.deleteIfExists(file);return true;}
        catch(IOException|RuntimeException failed){return false;}
    }
}
