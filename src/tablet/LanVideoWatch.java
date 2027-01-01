package local.padside.touch;

/** Count real decoder presentation progress, never screen content. Silence
 * without a queued image is a perfectly healthy, idle desktop. Times in ms.
 */
final class LanVideoWatch {
    enum Action { NONE, REFRESH, RECONNECT }
    private long first=-1,latest=-1,shown=-1,waiting=-1;
    private boolean refreshed;
    synchronized void queued(long pts,long now){
        if(pts<=shown)return;
        latest=pts;
        if(waiting<0){first=pts;waiting=now;refreshed=false;}
    }
    synchronized void presented(long pts,long now){
        if(pts<=shown)return;
        shown=pts;
        if(waiting<0||pts<first)return;
        refreshed=false;
        if(pts>=latest){first=-1;waiting=-1;}
        else {first=pts+1;waiting=now;}
    }
    synchronized Action check(long now){
        if(waiting<0||now<waiting)return Action.NONE;
        if(now-waiting>=3600&&refreshed)return Action.RECONNECT;
        if(now-waiting>=1050&&!refreshed){refreshed=true;return Action.REFRESH;}
        return Action.NONE;
    }
}
