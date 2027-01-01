package local.padside.touch;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.hardware.display.DisplayManager;
import android.os.Build;
import android.util.DisplayMetrics;
import android.view.Display;
import android.view.Surface;
import android.view.Window;
import android.view.WindowManager;

/** Snapshot endpoint for the USB host. The manifest restricts this call to the shell. */
public final class DisplayCaps extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
        if (!"local.padside.touch.DISPLAY_CAPS".equals(intent.getAction())) return;
        Context app=context.getApplicationContext();
        PendingResult response=goAsync();
        new Thread(()->{
            try {
                PanelProfile physical=panel(app);
                int limit=app.getSharedPreferences("tablet_ui",Context.MODE_PRIVATE).getBoolean("high",true)
                        ? PanelProfile.MAX_RATE:60;
                PanelProfile selected=physical==null?null:new VideoCapabilities()
                        .negotiate(physical,physical.width,physical.height,limit,3);
                boolean busy=DisplayActivity.displayBusy() || ProjectionLease.busy(app.getNoBackupFilesDir());
                if(selected!=null)response.setResult(busy?28:27,selected.report(),null);
                else response.setResult(busy?28:29,null,null);
            } catch (RuntimeException unavailable) {
                response.setResult(29,null,null);
            } finally {
                response.finish();
            }
        },"MorkSidePad panel probe").start();
    }

    static String product() {
        if ("liuqin".equals(Build.DEVICE) && "23046RP50C".equals(Build.MODEL)) return "Xiaomi Pad 6 Pro";
        return Build.MODEL;
    }

    static Display current(Context context) {
        if (context.isUiContext()) {
            try {
                Display target=context.getDisplay();
                if (target!=null) return target;
            } catch (UnsupportedOperationException ignored) { }
        }
        DisplayManager manager=context.getSystemService(DisplayManager.class);
        return manager==null?null:manager.getDisplay(Display.DEFAULT_DISPLAY);
    }

    static PanelProfile panel(Context context) { return panel(current(context)); }

    static PanelProfile panel(Display display) {
        if (display == null) return null;
        Display.Mode active = display.getMode();
        Display.Mode[] modes = display.getSupportedModes();
        float[] supported = new float[modes.length];
        for (int i=0;i<modes.length;i++) {
            Display.Mode mode=modes[i];
            if (mode.getPhysicalWidth()==active.getPhysicalWidth() && mode.getPhysicalHeight()==active.getPhysicalHeight())
                supported[i]=mode.getRefreshRate();
        }
        int[] rates = PanelProfile.rates(supported, active.getRefreshRate());
        DisplayMetrics metrics = new DisplayMetrics();
        display.getRealMetrics(metrics);
        int width = Math.max(active.getPhysicalWidth(), active.getPhysicalHeight());
        int height = Math.min(active.getPhysicalWidth(), active.getPhysicalHeight());
        int[] fit = PanelProfile.fit(width, height, 1);
        if (fit == null) return null;
        int density = PanelProfile.dpi(metrics.xdpi, metrics.ydpi, metrics.densityDpi);
        int dpi = Math.max(70, Math.min(1000, Math.round(density * (fit[0]/(float)width))));
        return new PanelProfile(fit[0], fit[1], dpi, rates, Math.min(144, rates[rates.length-1]), 3);
    }

    static void clear(Window window, Surface surface) {
        try {
            WindowManager.LayoutParams params=window.getAttributes();
            if(params.preferredDisplayModeId!=0||params.preferredRefreshRate!=0) {
                params.preferredDisplayModeId=0;params.preferredRefreshRate=0;
                window.setAttributes(params);
            }
            if(surface!=null&&surface.isValid())surface.setFrameRate(0f,Surface.FRAME_RATE_COMPATIBILITY_DEFAULT);
        } catch(RuntimeException ignored) { }
    }

    static void request(Window window, Display display, Surface surface, int fps) {
        if (display == null || fps < 30) return;
        try {
            PanelProfile profile = panel(display);
            if (profile == null) return;
            int desired = PanelProfile.targetPanel(profile.panelRates,fps);
            Display.Mode active = display.getMode();
            for (Display.Mode mode : display.getSupportedModes()) {
                if (mode.getPhysicalWidth() != active.getPhysicalWidth() || mode.getPhysicalHeight() != active.getPhysicalHeight()
                        || Math.round(mode.getRefreshRate()) != desired) continue;
                WindowManager.LayoutParams params = window.getAttributes();
                if (params.preferredDisplayModeId != mode.getModeId() || params.preferredRefreshRate != mode.getRefreshRate()) {
                    params.preferredDisplayModeId=mode.getModeId();
                    params.preferredRefreshRate=mode.getRefreshRate();
                    window.setAttributes(params);
                }
                if (surface != null && surface.isValid())
                    surface.setFrameRate(mode.getRefreshRate(), Surface.FRAME_RATE_COMPATIBILITY_DEFAULT, Surface.CHANGE_FRAME_RATE_ALWAYS);
                break;
            }
        } catch (RuntimeException ignored) {
            // The system owns the final mode, e.g. in battery saver and split screen.
        }
    }
}
