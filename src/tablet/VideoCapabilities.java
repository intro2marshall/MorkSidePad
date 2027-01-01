package local.padside.touch;

import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.media.MediaFormat;
import android.view.Surface;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** Inspect public codec capabilities off the UI thread. No decoder is opened until a session starts. */
final class VideoCapabilities {
    private static final class Decoder {
        final MediaCodecInfo info;
        final MediaCodecInfo.CodecCapabilities capabilities;
        final int format;
        Decoder(MediaCodecInfo info, String mime, int format) {
            this.info=info;
            this.capabilities=info.getCapabilitiesForType(mime);
            this.format=format;
        }
        boolean supports(int width, int height, int fps) {
            if (fps > 60 && !info.isHardwareAccelerated()) return false;
            try {
                MediaCodecInfo.VideoCapabilities video=capabilities.getVideoCapabilities();
                return video!=null && video.areSizeAndRateSupported(width,height,fps);
            } catch (RuntimeException unavailable) { return false; }
        }
    }

    private final List<Decoder> decoders = new ArrayList<>();

    VideoCapabilities() {
        try {
            for (MediaCodecInfo info : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
                if (info.isEncoder() || info.isAlias()) continue;
                for (String mime : info.getSupportedTypes()) {
                    int format = MediaFormat.MIMETYPE_VIDEO_HEVC.equalsIgnoreCase(mime) ? PanelProfile.HEVC :
                        MediaFormat.MIMETYPE_VIDEO_AVC.equalsIgnoreCase(mime) ? PanelProfile.AVC : 0;
                    if (format == 0) continue;
                    try { decoders.add(new Decoder(info,mime,format)); } catch (RuntimeException ignored) { }
                }
            }
        } catch (RuntimeException ignored) { }
        decoders.sort((a,b)->Boolean.compare(b.info.isHardwareAccelerated(),a.info.isHardwareAccelerated()));
    }

    PanelProfile negotiate(PanelProfile panel, int viewWidth, int viewHeight, int limit, int allowed) {
        return panel.negotiate(viewWidth,viewHeight,limit,allowed,this::formats);
    }

    private int formats(int width,int height,int fps,int allowed) {
        int available=0;
        for(Decoder entry:decoders)
            if ((allowed&entry.format)!=0 && entry.supports(width,height,fps)) available|=entry.format;
        return available;
    }

    MediaCodec open(PanelProfile profile, int format, byte[] parameters, Surface surface) throws IOException {
        String mime = format==PanelProfile.HEVC ? MediaFormat.MIMETYPE_VIDEO_HEVC : MediaFormat.MIMETYPE_VIDEO_AVC;
        for (Decoder entry : decoders) {
            if (format != entry.format || !entry.supports(profile.width,profile.height,profile.fps)) continue;
            // Some vendor decoders reject otherwise advertised low-latency parameters.
            for (int attempt=0;attempt<2;attempt++) {
                MediaCodec codec=null;
                try {
                    if (!surface.isValid()) throw new IOException("surface unavailable");
                    MediaFormat f=MediaFormat.createVideoFormat(mime,profile.width,profile.height);
                    if (format==PanelProfile.AVC) {
                        int pps = avcPpsOffset(parameters);
                        if (pps<0) throw new IOException("missing AVC parameter sets");
                        f.setByteBuffer("csd-0", ByteBuffer.wrap(Arrays.copyOf(parameters,pps)));
                        f.setByteBuffer("csd-1", ByteBuffer.wrap(Arrays.copyOfRange(parameters,pps,parameters.length)));
                    } else f.setByteBuffer("csd-0", ByteBuffer.wrap(parameters));
                    f.setInteger(MediaFormat.KEY_FRAME_RATE,profile.fps);
                    if (attempt==0) {
                        f.setInteger(MediaFormat.KEY_MAX_WIDTH,profile.width);
                        f.setInteger(MediaFormat.KEY_MAX_HEIGHT,profile.height);
                        f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE,Math.max(2097152,Math.min(8388608,
                            profile.width*profile.height)));
                        if (entry.capabilities.isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency))
                            f.setInteger(MediaFormat.KEY_LOW_LATENCY,1);
                        f.setInteger(MediaFormat.KEY_OPERATING_RATE,profile.fps);
                        f.setInteger(MediaFormat.KEY_PRIORITY,0);
                    }
                    codec = MediaCodec.createByCodecName(entry.info.getName());
                    codec.configure(f,surface,null,0);
                    return codec;
                } catch (RuntimeException | IOException unavailable) {
                    if (codec!=null) try { codec.release(); } catch (RuntimeException ignored) { }
                    if (!surface.isValid()) throw new IOException("surface lost");
                }
            }
        }
        throw new IOException("decoder unavailable");
    }

    static int avcPpsOffset(byte[] data) {
        boolean sps=false;
        for (int i=0;i+3<data.length;i++) {
            if (data[i]!=0 || data[i+1]!=0) continue;
            int start=data[i+2]==1?i+3:data[i+2]==0 && data[i+3]==1?i+4:0;
            if (start==0 || start>=data.length) continue;
            int type=data[start]&31;
            if (type==7) sps=true;
            if (sps && type==8) return i;
            i=start;
        }
        return -1;
    }
}
