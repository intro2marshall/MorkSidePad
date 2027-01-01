// Public JNI callback ABI adapted from AirPlayer v0.3.0, GPL-3.0, see airplay/.
package io.github.seancheung.airplayer.bridge;

public interface RaopCallbackHandler {
    void onVideoData(byte[] data,long ntpTimeNs,boolean isH265);
    void onAudioData(byte[] data,int ct,long ntpTimeNs,int seqNum);
    void onAudioFormat(int ct,int spf,boolean usingScreen);
    void onVideoSize(float srcW,float srcH,float w,float h);
    void onVolumeChange(float volume);
    void onConnectionInit();
    void onConnectionDestroy();
    void onConnectionReset(int reason);
    void onDisplayPin(String pin);
    void onMetadata(byte[] data);
    void onCoverArt(byte[] data);
    void onProgress(long start,long curr,long end);
    void onDacpId(String dacpId,String activeRemote);
    void onAudioOnly(boolean audioOnly);
    void onVideoPlay(String location,float startPosition);
    void onVideoScrub(float position);
    void onVideoRate(float rate);
    void onVideoStop();
    double[] onVideoPlaybackInfo();
    float onVideoPlaylistRemove();
    void onPhoto(byte[] data,String assetKey,String action,String transition);
}
