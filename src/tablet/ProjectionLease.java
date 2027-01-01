package local.padside.touch;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.channels.FileLock;

/** Exclusive across the UI and :airplay processes. Kernel release survives process death. */
final class ProjectionLease implements AutoCloseable {
    private final File file;
    private FileOutputStream target;
    private FileLock lock;

    ProjectionLease(File directory){file=new File(directory,"projection-v1.lock");}

    synchronized boolean enter() {
        if(lock!=null && lock.isValid())return true;
        close();
        try {
            target=new FileOutputStream(file,true);
            lock=target.getChannel().tryLock();
            if(lock!=null) return true;
        }catch(IOException|RuntimeException unavailable){ }
        close();
        return false;
    }

    @Override public synchronized void close() {
        try{if(lock!=null)lock.release();}catch(IOException|RuntimeException ignored){}
        try{if(target!=null)target.close();}catch(IOException|RuntimeException ignored){}
        lock=null;
        target=null;
    }

    static boolean busy(File directory){
        try(ProjectionLease check=new ProjectionLease(directory)){return !check.enter();}
    }
}
