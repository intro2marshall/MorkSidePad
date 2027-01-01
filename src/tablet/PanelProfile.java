package local.padside.touch;

import java.nio.ByteBuffer;
import java.util.TreeSet;
import java.util.Arrays;

/** Immutable stream geometry. All dimensions use pixels, not Android dp. */
final class PanelProfile {
    static final int MAX_EDGE = 4096, MAX_PIXELS = MAX_EDGE * 2560, MAX_RATE = 144;
    static final int AVC = 1, HEVC = 2;
    final int width, height, dpi, fps, codecs;
    final int[] panelRates;

    PanelProfile(int w, int h, int density, int[] rates, int requested, int mask) {
        if (!validSize(w, h) || mask < 1 || mask > 3 || rates.length == 0 ||
                density < 70 || density > 1000 || requested < 30 || requested > MAX_RATE) {
            throw new IllegalArgumentException("display profile");
        }
        width = w;
        height = h;
        dpi = density;
        panelRates = rates.clone();
        fps = requested;
        codecs = mask;
    }

    static boolean validSize(int w, int h) {
        return w >= 320 && h >= 320 && w <= MAX_EDGE && h <= MAX_EDGE
            && ((w | h) & 1) == 0 && w * h <= MAX_PIXELS;
    }

    // Preserve the panel's aspect for portrait, 4:3, 16:9, 16:10 and odd native sizes.
    static int[] fit(int w, int h, double scale) {
        if (w < 320 || h < 320 || !Double.isFinite(scale) || scale <= 0) return null;
        double bounded = Math.min(1, Math.min(scale, Math.min((double) MAX_EDGE / Math.max(w, h),
                Math.sqrt(MAX_PIXELS / ((double)w * h)))));
        int x = (int)(w * bounded) & ~1;
        int y = (int)(h * bounded) & ~1;
        return validSize(x, y) ? new int[]{x,y} : null;
    }

    static int dpi(float xdpi, float ydpi, int androidDpi) {
        // The physical axes have priority over Android's configurable UI density.
        if (Float.isFinite(xdpi) && Float.isFinite(ydpi) && xdpi >= 70 && xdpi <= 1000 &&
                ydpi >= 70 && ydpi <= 1000 && Math.abs(xdpi - ydpi) < Math.max(xdpi, ydpi)*.1f)
            return Math.round((xdpi + ydpi) / 2);
        return androidDpi >= 70 && androidDpi <= 1000 ? androidDpi : 160;
    }

    static int[] rates(float[] supported, float current) {
        TreeSet<Integer> values = new TreeSet<>();
        for (float rate : supported) addRate(values, rate);
        addRate(values, current);
        if (values.isEmpty()) values.add(60);
        int[] result = new int[values.size()];
        int index = 0;
        for (int value : values) result[index++] = value;
        return result;
    }

    private static void addRate(TreeSet<Integer> values, float hz) {
        if (Float.isFinite(hz) && hz >= 29.5f && hz < 1000) values.add(Math.round(hz));
    }

    static int limit(int max) { return max >= 30 ? Math.min(MAX_RATE, max) : MAX_RATE; }

    // Source fps may be lower than a panel mode. Prefer a native mode at or below
    // the limit. A fixed 120 Hz panel still permits 60 fps over standard Wi-Fi.
    static int[] candidates(int[] modes, int max) {
        TreeSet<Integer> values = new TreeSet<>();
        int ceiling = Math.min(limit(max), modes[modes.length-1]);
        for (int hz : modes) if (hz <= ceiling) values.add(hz);
        if (ceiling >= 60) values.add(60);
        if (values.isEmpty() || modes[modes.length-1] > MAX_RATE && ceiling == MAX_RATE) values.add(ceiling);
        values.add(30);
        int[] result = new int[values.size()];
        int i = 0;
        for (int value : values.descendingSet()) result[i++] = value;
        return result;
    }

    static int streamLimit(boolean wireless, boolean fastWireless, int usbLimit, boolean high, int ceiling) {
        int requested=wireless?(fastWireless?MAX_RATE:60):limit(usbLimit);
        return Math.min(ceiling, high?requested:Math.min(requested,60));
    }

    interface DecoderSupport { int formats(int w,int h,int hz,int allowed); }

    // Use the same geometry, decoder check and preference ceiling for USB discovery
    // and for the stream itself. Only show the emergency 30 fps tier if necessary
    // or if it is an actual physical mode.
    PanelProfile negotiate(int viewWidth, int viewHeight, int max, int allowed, DecoderSupport support) {
        int[] choices=candidates(panelRates,max);
        int priorW=-1,priorH=-1;
        for(double scale:new double[]{1,.9375,.875,.8,.75,2.0/3,.6,.5,.4,.33,.25}){
            int[] size=fit(viewWidth,viewHeight,scale);
            if(size==null)break;
            int w=size[0],h=size[1];
            if(w==priorW&&h==priorH)continue;
            priorW=w;priorH=h;
            int[] rates=new int[choices.length];
            int count=0,mask=0;
            for(int i=choices.length-1;i>=0;i--){
                int hz=choices[i];
                int formats=support.formats(w,h,hz,allowed)&allowed;
                if(formats==0)continue;
                rates[count++]=hz;
                mask=formats;
            }
            if(count==0)continue;
            int offset=count>1&&rates[0]==30&&Arrays.binarySearch(panelRates,30)<0?1:0;
            int density=Math.max(70,Math.min(1000,Math.round(dpi*(Math.max(w,h)/(float)width))));
            return new PanelProfile(w,h,density,Arrays.copyOfRange(rates,offset,count),rates[count-1],mask);
        }
        return null;
    }

    static int targetPanel(int[] modes, int requested) {
        for (int rate : modes) if (rate >= requested && rate % requested == 0) return rate;
        for (int rate : modes) if (rate >= requested) return rate;
        return modes[modes.length-1];
    }

    PanelProfile withMask(int mask) {
        return new PanelProfile(width,height,dpi,panelRates,fps,mask);
    }

    byte[] hello(boolean wifi) {
        return ByteBuffer.allocate(15).put((byte)1).putInt(10).putShort((short)2)
            .putShort((short)width).putShort((short)height).putShort((short)dpi)
            .put((byte)fps).put((byte)((wifi ? 0x80 : 0) | codecs)).array();
    }

    String ratesText(String separator) {
        StringBuilder result = new StringBuilder();
        for (int hz : panelRates) {
            if (result.length() > 0) result.append(separator);
            result.append(hz);
        }
        return result.toString();
    }

    String report() { return Math.max(width,height)+","+Math.min(width,height)+","+dpi+","+ratesText("|"); }

    static String airName(String device) {
        StringBuilder title = new StringBuilder();
        if (device != null) {
            for (int i=0;i<device.length() && title.length()<28;i++) {
                char c = device.charAt(i);
                if (c>='a'&&c<='z'||c>='A'&&c<='Z'||c>='0'&&c<='9'||c=='-'||c=='_') title.append(c);
                else if (c==' '&&title.length()>0&&title.charAt(title.length()-1)!=' ') title.append(c);
            }
        }
        String name = title.toString().trim();
        return "MorkSidePad - " + (name.isEmpty() ? "Android" : name);
    }
}
