package local.padside.touch;

/** UI-thread-only coverage of the Mac's nonactivating keyboard. Data comes
 * exclusively from this connection's verified USB editor. A missing heartbeat
 * restores desktop delivery on the next contact, even after a Mac crash. */
final class KeyboardRegion {
    static final long TTL_MS=2600;
    private int offer,low,high;
    private long deadline;
    void set(int id,int start,int end,long now){
        if(id==0 || start<0 || end>65535 || end-start<27000 || end-start>41500){
            offer=0;deadline=0;return;
        }
        offer=id;low=start;high=end;deadline=now+TTL_MS;
    }
    int at(int y,long time){
        return offer!=0&&time<deadline&&y>=low&&y<=high ? offer:0;
    }
    static final class Gesture {
        private int held;
        int route(boolean down,boolean end,int offer){
            if(down)held=offer;
            int saved=held;
            if(end)held=0;
            return saved;
        }
    }
}
