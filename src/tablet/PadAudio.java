package local.padside.touch;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.media.AudioAttributes;
import android.media.AudioDeviceInfo;
import android.media.AudioFocusRequest;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioRouting;
import android.media.AudioTrack;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.os.Build;
import android.os.SystemClock;
import android.view.Surface;
import android.view.View;
import android.view.ViewTreeObserver;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.concurrent.atomic.AtomicReference;

/** Foreground-only PCM playback. No recorder, service, network listener or volume changes. */
final class PadAudio {
    private static final String ACTION="local.padside.touch.PLAY_AUDIO";
    private static final String SENDER_PERMISSION="android.permission.DUMP";
    private static final int INITIAL_MS=2000;
    private final DisplayActivity owner;
    private final AtomicReference<Feed> current=new AtomicReference<>();
    private View decor;
    private boolean registered, destroyed;
    private volatile boolean focused;
    private volatile int wirelessEpoch=-1;

    PadAudio(DisplayActivity owner){this.owner=owner;}

    private final ViewTreeObserver.OnWindowFocusChangeListener windowFocus=value->{
        focused=value;
        if(!value)stop();
    };

    private static boolean speaker(AudioDeviceInfo device){
        return device!=null && device.isSink() &&
            (device.getType()==AudioDeviceInfo.TYPE_BUILTIN_SPEAKER ||
             device.getType()==AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE);
    }

    private boolean visible(boolean lan,int epoch){
        Surface surface=owner.surface;
        return focused && owner.foreground && surface!=null && surface.isValid() &&
            (lan ? owner.wirelessRendered(epoch):owner.usbVideo());
    }

    private final BroadcastReceiver receiver=new BroadcastReceiver(){
        @Override public void onReceive(Context context,Intent intent){
            if(!registered || !ACTION.equals(intent.getAction()) ||
               !owner.getPackageName().equals(intent.getPackage()) || !owner.hasWindowFocus())return;
            final String id;
            final int port;
            try{
                id=intent.getStringExtra("session");
                port=intent.getIntExtra("port",0);
            }catch(RuntimeException invalid){return;}
            final int epoch=owner.sequence;
            if(!AudioFrames.accepts(id,port,owner.port) || !visible(false,epoch))return;
            Feed previous=current.get();
            if(previous!=null && id.equals(previous.id))return;
            Feed next=new Feed(id,epoch,null);
            if(!current.compareAndSet(previous,next))return;
            if(previous!=null)previous.cancel();
            next.start();
        }
    };

    // Register only for the resumed Activity. A new connection always requires a fresh command.
    void resume(){
        if(destroyed || registered)return;
        decor=owner.getWindow().getDecorView();
        focused=owner.hasWindowFocus();
        decor.getViewTreeObserver().addOnWindowFocusChangeListener(windowFocus);
        IntentFilter filter=new IntentFilter(ACTION);
        try{
            if(Build.VERSION.SDK_INT>=33)
                owner.registerReceiver(receiver,filter,SENDER_PERMISSION,owner.ui,Context.RECEIVER_EXPORTED);
            else owner.registerReceiver(receiver,filter,SENDER_PERMISSION,owner.ui);
            registered=true;
        }catch(RuntimeException unavailable){pause();}
    }

    void pause(){
        focused=false;
        if(registered){
            registered=false;
            try{owner.unregisterReceiver(receiver);}catch(IllegalArgumentException ignored){}
        }
        if(decor!=null){
            ViewTreeObserver observer=decor.getViewTreeObserver();
            if(observer.isAlive())observer.removeOnWindowFocusChangeListener(windowFocus);
            decor=null;
        }
        stop();
    }

    void destroy(){destroyed=true;pause();}

    void enableWireless(int epoch){
        if(!owner.wirelessRendered(epoch))return;
        wirelessEpoch=epoch;
        owner.offerControl(LanAudio.ack(0,0,LanAudio.CAPABLE),epoch);
    }
    void packet(int epoch,int kind,ByteBuffer payload){
        if(wirelessEpoch!=epoch||!owner.wirelessRendered(epoch)||payload.remaining()<4)return;
        int ticket=payload.getInt();
        if(ticket==0)return;
        Feed active=current.get();
        if(kind==LanAudio.STOP && !payload.hasRemaining()){
            if(active!=null&&active.lan!=null&&active.lan.id==ticket)active.cancel();
            owner.offerControl(LanAudio.ack(ticket,0,LanAudio.STOPPED),epoch);
            return;
        }
        if(kind==LanAudio.OPEN && !payload.hasRemaining()){
            if(!visible(true,epoch)||active!=null){
                owner.offerControl(LanAudio.ack(ticket,0,LanAudio.FAILED),epoch);return;
            }
            Feed next=new Feed(null,epoch,new LanAudio(ticket));
            if(current.compareAndSet(null,next))next.start();
            else owner.offerControl(LanAudio.ack(ticket,0,LanAudio.FAILED),epoch);
            return;
        }
        if(kind!=LanAudio.DATA||active==null||active.lan==null||active.epoch!=epoch||active.lan.id!=ticket)return;
        if(!active.primed||!active.lan.offer(payload,SystemClock.elapsedRealtime())){
            active.cancel();
            owner.offerControl(LanAudio.ack(ticket,0,LanAudio.FAILED),epoch);
        }
    }

    // Also called when the USB or authenticated wireless stream ends.
    void stop(){
        Feed active=current.getAndSet(null);
        if(active!=null)active.cancel();
    }

    private final class Feed extends Thread implements AudioFrames.Sink {
        final String id;
        final int epoch;
        final LocalSocket socket;
        final LanAudio lan;
        private volatile long deadline;
        private boolean streaming;
        private String startupStage="connection";
        private long nextVolumeCheck;
        private AudioManager manager;
        private AudioFocusRequest focus;
        private AudioTrack track;
        private final AudioFrames.Progress progress=new AudioFrames.Progress();
        private volatile boolean primed;
        private final AudioRouting.OnRoutingChangedListener routeChanged=route->{
            if(current.get()!=this)return;
            try{
                AudioDeviceInfo out=route.getRoutedDevice();
                if((primed || out!=null) && !speaker(out))cancel();
            }catch(RuntimeException unavailable){cancel();}
        };
        Feed(String id,int epoch,LanAudio lan){
            super(lan==null?"padside USB PCM":"padside Wi-Fi PCM");
            this.lan=lan;socket=lan==null?new LocalSocket():null;
            this.id=id;
            this.epoch=epoch;
            deadline=SystemClock.elapsedRealtime()+INITIAL_MS;
        }

        private boolean valid(){
            return current.get()==this && owner.sequence==epoch && visible(lan!=null,epoch) &&
                SystemClock.elapsedRealtime()<deadline;
        }
        private void check() throws IOException {if(!valid())throw new IOException();}

        // Enforce a deadline for a complete block even if a peer dribbles partial reads.
        private final Runnable watchdog=new Runnable(){
            @Override public void run(){
                if(current.get()!=Feed.this)return;
                if(!valid() || !owner.hasWindowFocus()){cancel();return;}
                owner.ui.postDelayed(this,Math.max(1,Math.min(150,deadline-SystemClock.elapsedRealtime())));
            }
        };

        private synchronized void silence(){
            if(track==null)return;
            try{track.pause();}catch(RuntimeException ignored){}
            try{track.flush();}catch(RuntimeException ignored){}
        }

        void cancel(){
            current.compareAndSet(this,null);
            owner.ui.removeCallbacks(watchdog);
            silence();
            if(lan!=null){lan.clear();interrupt();return;}
            // Shutdown wakes the reader even when a video teardown runs on another thread.
            try{socket.shutdownInput();}catch(IOException|RuntimeException ignored){}
            try{socket.shutdownOutput();}catch(IOException|RuntimeException ignored){}
            try{socket.close();}catch(IOException|RuntimeException ignored){}
        }

        @Override public void run(){
            try{
                check();
                owner.ui.postDelayed(watchdog,150);
                if(lan!=null){pumpWireless();return;}
                socket.connect(new LocalSocketAddress("padside_audio_"+id,LocalSocketAddress.Namespace.ABSTRACT));
                socket.setSoTimeout(INITIAL_MS);
                check();
                AudioFrames.pump(id,socket.getInputStream(),socket.getOutputStream(),this);
            }catch(IOException|RuntimeException ended){
                // A stage name is sufficient to distinguish startup failures.
                if(!streaming && current.get()==this)
                    android.util.Log.w("PadsideAudio","Playback unavailable at "+startupStage);
            }finally{
                boolean report=lan!=null && current.get()==this;
                cancel();
                if(report)owner.offerControl(LanAudio.ack(lan.id,0,LanAudio.FAILED),epoch);
                AudioTrack old;
                synchronized(this){old=track;track=null;}
                if(old!=null){
                    try{old.removeOnRoutingChangedListener(routeChanged);}catch(RuntimeException ignored){}
                    try{old.release();}catch(RuntimeException ignored){}
                }
                if(focus!=null)try{manager.abandonAudioFocusRequest(focus);}catch(RuntimeException ignored){}
            }
        }

        private void pumpWireless() throws IOException {
            activate();
            if(!owner.offerControl(LanAudio.ack(lan.id,0,LanAudio.READY),epoch))throw new IOException();
            boolean audible=false;
            while(valid()){
                LanAudio.Block block;
                try{block=lan.next(audible?235:850);}
                catch(InterruptedException end){return;}
                if(block==null||SystemClock.elapsedRealtime()-block.queued>130)throw new IOException();
                if(!audible){
                    for(byte sample:block.bytes)if(sample!=0){
                        if(!streaming)throw new IOException();
                        audible=true;
                        break;
                    }
                }
                enqueue(block.bytes);
                // The tap is switched only after the silent block is ACKed.
                // Avoid tearing down the track during that first HAL change.
                if(!audible)deadline=SystemClock.elapsedRealtime()+900;
                if(!owner.offerControl(LanAudio.ack(lan.id,block.serial,LanAudio.ACCEPTED),epoch))throw new IOException();
            }
        }
        private void checkVolume() throws IOException {
            if(manager.isStreamMute(AudioManager.STREAM_MUSIC) ||
               manager.getStreamVolume(AudioManager.STREAM_MUSIC)<=0)throw new IOException();
            nextVolumeCheck=SystemClock.elapsedRealtime()+250;
        }
        @Override public void activate() throws IOException {
            check();
            startupStage="speaker route";
            manager=owner.getSystemService(AudioManager.class);
            if(manager==null)throw new IOException();
            checkVolume();
            AudioAttributes attributes=new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .setAllowedCapturePolicy(AudioAttributes.ALLOW_CAPTURE_BY_NONE).build();
            // Respect the active Android route, including plugged-in and Bluetooth devices.
            // Never select an output, even when a speaker exists alongside a headset.
            if(Build.VERSION.SDK_INT>=33){
                for(AudioDeviceInfo device:manager.getAudioDevicesForAttributes(attributes))
                    if(!speaker(device))throw new IOException();
            }
            startupStage="focus";
            AudioFocusRequest request=new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(attributes).setAcceptsDelayedFocusGain(false).setWillPauseWhenDucked(true)
                .setOnAudioFocusChangeListener(change->{
                    if(change!=AudioManager.AUDIOFOCUS_GAIN)cancel();
                },owner.ui).build();
            if(manager.requestAudioFocus(request)!=AudioManager.AUDIOFOCUS_REQUEST_GRANTED)throw new IOException();
            focus=request;
            check();
            startupStage="output format";
            int rate=AudioFrames.RATE, channels=AudioFormat.CHANNEL_OUT_STEREO, pcm=AudioFormat.ENCODING_PCM_16BIT;
            int minimum=AudioTrack.getMinBufferSize(rate,channels,pcm);
            if(minimum<=0)throw new IOException();
            AudioTrack output=new AudioTrack.Builder()
                .setAudioAttributes(attributes)
                .setAudioFormat(new AudioFormat.Builder().setSampleRate(rate).setChannelMask(channels)
                    .setEncoding(pcm).build())
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                .setBufferSizeInBytes(Math.max(minimum,AudioFrames.STEADY_FRAMES*AudioFrames.ALIGN)).build();
            synchronized(this){
                track=output;
                check();
                if(track.getState()!=AudioTrack.STATE_INITIALIZED ||
                   track.setStartThresholdInFrames(AudioFrames.SAMPLES)<=0)throw new IOException();
                track.addOnRoutingChangedListener(routeChanged,owner.ui);
                track.play();
                if(track.getPlayState()!=AudioTrack.PLAYSTATE_PLAYING)throw new IOException();
            }
            // Some devices expose the real route only after the track starts.
            // Prime with silence only. The Mac may send content once we signal READY.
            // Cold-start latency can exceed one steady-state write deadline.
            // Keep the full hardware buffer until the speaker clock has started.
            startupStage="speaker warmup";
            long until=SystemClock.elapsedRealtime()+AudioFrames.WARMUP_MS;
            int start=track.getPlaybackHeadPosition();
            byte[] silence=new byte[AudioFrames.BYTES];
            for(;;){
                check();
                if(SystemClock.elapsedRealtime()>=until)throw new IOException();
                AudioDeviceInfo device=track.getRoutedDevice();
                if(device!=null && !speaker(device))throw new IOException();
                if(device!=null && track.getPlaybackHeadPosition()!=start)break;
                writeBlock(silence,until);
                SystemClock.sleep(10);
            }
            check();
            startupStage="steady buffer";
            int size=track.setBufferSizeInFrames(AudioFrames.STEADY_FRAMES);
            // AudioFlinger can round the requested size up to its hardware
            // minimum. Do not reject that route if real-time writes work.
            if(size<AudioFrames.SAMPLES || size>track.getBufferCapacityInFrames())throw new IOException();
            // Some routes keep 80 ms of existing samples after reducing the
            // effective buffer to 30 ms. Let the hardware drain those locally.
            // Never pause/flush here: that would trigger another cold start.
            startupStage="steady playback";
            AudioFrames.Warmup ready=new AudioFrames.Warmup(track.getPlaybackHeadPosition());
            for(;;){
                long began=SystemClock.elapsedRealtime();
                writeBlock(silence,until);
                int position=track.getPlaybackHeadPosition();
                long now=SystemClock.elapsedRealtime();
                if(now>=until || !speaker(track.getRoutedDevice()) ||
                   track.getPlayState()!=AudioTrack.PLAYSTATE_PLAYING)throw new IOException();
                if(ready.accepted(now-began,position)){
                    progress.moving(now,position);
                    break;
                }
            }
            checkVolume();
            check();
            startupStage="first PCM block";
            primed=true;
            deadline=SystemClock.elapsedRealtime()+INITIAL_MS;
        }

        private void writeBlock(byte[] block,long until) throws IOException {
            int offset=0;
            while(offset<block.length){
                int n;
                synchronized(this){
                    check();
                    if(SystemClock.elapsedRealtime()>=until)throw new IOException();
                    n=track.write(block,offset,block.length-offset,AudioTrack.WRITE_NON_BLOCKING);
                }
                if(n<0 || n%AudioFrames.ALIGN!=0 || n>block.length-offset)throw new IOException();
                if(n==0)SystemClock.sleep(1);
                offset+=n;
            }
        }

        @Override public void enqueue(byte[] block) throws IOException {
            check();
            if(SystemClock.elapsedRealtime()>=nextVolumeCheck)checkVolume();
            if(!speaker(track.getRoutedDevice()) || track.getPlayState()!=AudioTrack.PLAYSTATE_PLAYING)
                throw new IOException();
            // This bounds a stall, not buffering. The steady queue stays at
            // 30 ms. Speaker scheduling can briefly pause for 45–50 ms even
            // after warmup. The sender has a separate transport deadline.
            int timeout=streaming ? AudioFrames.WRITE_MS : AudioFrames.FIRST_WRITE_MS;
            writeBlock(block,SystemClock.elapsedRealtime()+timeout);
            check();
            long now=SystemClock.elapsedRealtime();
            if(!progress.moving(now,track.getPlaybackHeadPosition()))throw new IOException();
            if(!streaming){if(socket!=null)socket.setSoTimeout(AudioFrames.STALL_MS);streaming=true;}
            deadline=now+AudioFrames.STALL_MS;
        }
    }
}
