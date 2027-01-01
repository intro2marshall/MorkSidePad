package local.padside.touch;
import android.app.Activity;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.content.res.Resources;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.view.*;
import android.widget.*;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.*;
import org.robolectric.annotation.*;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.util.ReflectionHelpers;
import static org.junit.Assert.*;
import java.util.*;
@RunWith(RobolectricTestRunner.class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk={31,32,33,34,35,36,37}, qualifiers="w928dp-h580dp-land-xhdpi")
public class TabletRenderTest {
    private static View find(View v,String title){
        if(title.equals(v.getContentDescription()) || v instanceof TextView && title.equals(((TextView)v).getText().toString())) return v;
        if(v instanceof ViewGroup) for(int i=0;i<((ViewGroup)v).getChildCount();i++){
            View f=find(((ViewGroup)v).getChildAt(i),title); if(f!=null) return f;
        }
        return null;
    }
    private static Switch toggle(View view,String title){
        if(view instanceof Switch && title.equals(view.getContentDescription()))return (Switch)view;
        if(view instanceof ViewGroup)for(int i=0;i<((ViewGroup)view).getChildCount();i++){
            Switch found=toggle(((ViewGroup)view).getChildAt(i),title);
            if(found!=null)return found;
        }
        return null;
    }
    private static void visibleSwitch(Switch toggle,boolean checked){
        assertNotNull(toggle);assertEquals(checked,toggle.isChecked());
        toggle.jumpDrawablesToCurrentState();
        Bitmap pixels=Bitmap.createBitmap(toggle.getWidth(),toggle.getHeight(),Bitmap.Config.ARGB_8888);
        toggle.draw(new Canvas(pixels));
        int track=0,thumb=0;
        for(int y=0;y<pixels.getHeight();y++)for(int x=0;x<pixels.getWidth();x++){
            int color=pixels.getPixel(x,y);
            if(color==(checked?TabletStyle.BLUE:0xff5c606a))track++;
            if(color==Color.WHITE)thumb++;
        }
        pixels.recycle();
        assertTrue("Visible track "+track,track>30);assertTrue("Visible thumb "+thumb,thumb>30);
    }
    private static void click(View v,String title){
        View x=find(v,title);assertNotNull(title,x);
        while(!x.isClickable() && x.getParent() instanceof View) x=(View)x.getParent();
        assertTrue(title,x.performClick());
    }
    void shot(View t,String name,int width,int height)throws Exception{
        t.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY));
        t.layout(0,0,width,height);
        if (t.isLayoutRequested()) {
           t.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY));
           t.layout(0,0,width,height);
        }
        if (android.os.Build.VERSION.SDK_INT!=35)return;
        Bitmap bmp=Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888);
        Canvas c=new Canvas(bmp);t.draw(c);
        try(java.io.FileOutputStream o=new java.io.FileOutputStream("tablet-"+name+".png")){
            bmp.compress(Bitmap.CompressFormat.PNG,95,o);
        }
        bmp.recycle();
    }
    @Test public void launcherArtwork() throws Exception{
        Resources resources=RuntimeEnvironment.getApplication().getResources();
        AdaptiveIconDrawable icon=(AdaptiveIconDrawable)resources.getDrawable(R.mipmap.mork_launcher,null);
        Bitmap pixels=Bitmap.createBitmap(384,384,Bitmap.Config.ARGB_8888);
        icon.setBounds(0,0,384,384);icon.draw(new Canvas(pixels));
        assertEquals(Color.WHITE,pixels.getPixel(192,75));
        assertTrue(Color.blue(pixels.getPixel(192,192))>Color.red(pixels.getPixel(192,192)));
        if(android.os.Build.VERSION.SDK_INT==35)try(java.io.FileOutputStream out=new java.io.FileOutputStream("tablet-launcher.png")){
            pixels.compress(Bitmap.CompressFormat.PNG,95,out);
        }
        pixels.recycle();
    }
    @Test public void bluetoothLabels(){
        assertEquals("Mac mini",NativeTouch.peerName("  Ｍａｃ\n\u202Emini "));
        assertEquals("",NativeTouch.peerName(null));
        List<String> names=Arrays.asList("MacBook Air","macbook air","Mac mini");
        assertFalse(NativeTouch.uniqueName(names,0));
        assertFalse(NativeTouch.uniqueName(names,1));
        assertTrue(NativeTouch.uniqueName(names,2));
        assertFalse(NativeTouch.uniqueName(names,3));
    }
    @Test public void launcherStripsUntrustedExtras(){
        android.content.Intent start=new android.content.Intent();
        start.putExtra("port",21641).putExtra("touch_trial","invalid").putExtra("max_fps",40);
        org.robolectric.android.controller.ActivityController<HomeActivity> runner=Robolectric.buildActivity(HomeActivity.class,start);
        HomeActivity launcher=runner.create().get();
        android.content.Intent actual=Shadows.shadowOf(launcher).getNextStartedActivity();
        assertNotNull(actual);
        assertEquals(DisplayActivity.class.getName(),actual.getComponent().getClassName());
        assertNull(actual.getExtras());
        assertTrue(launcher.isFinishing());
        runner.destroy();
    }
    private static android.content.Intent cable(int port){
        return new android.content.Intent().putExtra("port",port).putExtra("computer_id","111111111111");
    }
    private static String rememberMac(LanPairStore store) throws Exception {
        // Ephemeral test-only identity. No local key, ADB or network connection is used.
        java.security.KeyPairGenerator generator=java.security.KeyPairGenerator.getInstance("EC");
        generator.initialize(new java.security.spec.ECGenParameterSpec("secp256r1"));
        byte[] encoded=generator.generateKeyPair().getPublic().getEncoded();
        byte[] point=Arrays.copyOfRange(encoded,encoded.length-65,encoded.length);
        assertTrue(store.edit(hosts->hosts.remember(point)));
        return store.snapshot().selectedId();
    }
    private static final class Relaunch {
        final android.os.Bundle state=new android.os.Bundle();
        final Object retained;
        Relaunch(ActivityController<DisplayActivity> old){
            DisplayActivity app=old.get();
            ReflectionHelpers.setField(app,"mChangingConfigurations",true);
            old.pause().stop().saveInstanceState(state);
            retained=app.onRetainNonConfigurationInstance();
            old.destroy();
        }
        ActivityController<DisplayActivity> rebuild(android.content.Intent original,boolean sameProcess){
            ActivityController<DisplayActivity> owner=Robolectric.buildActivity(DisplayActivity.class,original);
            if(sameProcess)Shadows.shadowOf(owner.get()).setLastNonConfigurationInstance(retained);
            return owner.create(state);
        }
    }
    // Mark the video loop as already running so a simulated Surface never
    // dials localhost. The real Activity still owns focus, consent and routing.
    private static DisplayActivity foregroundViewer(ActivityController<DisplayActivity> owner){
        DisplayActivity app=owner.get();
        app.alive=true;
        owner.start().resume().visible().windowFocusChanged(true);
        return app;
    }
    private static int usbQuery(DisplayActivity app,String action,int port){
        int[] result={-1};
        android.content.Intent query=new android.content.Intent("local.padside.touch."+action)
            .setPackage(app.getPackageName()).putExtra("port",port);
        app.sendOrderedBroadcast(query,"android.permission.DUMP",new android.content.BroadcastReceiver(){
            public void onReceive(android.content.Context context,android.content.Intent reply){
                result[0]=getResultCode();
            }
        },app.ui,0,null,null);
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
        return result[0];
    }
    @Test public void bluetoothPickerKeepsOnlyItsOwnFocusedLease() throws Exception {
        ActivityController<DisplayActivity> owner=Robolectric.buildActivity(DisplayActivity.class,cable(41124)).create();
        DisplayActivity app=foregroundViewer(owner);
        PanelProfile panel=ReflectionHelpers.getField(app,"panel");
        app.width=panel.width;app.height=panel.height;
        app.showing=true;app.writer=new java.io.DataOutputStream(new java.io.ByteArrayOutputStream());
        GestureInput gestures=ReflectionHelpers.getField(app,"gestures");
        ReflectionHelpers.setField(gestures,"stream",app.sequence);
        ReflectionHelpers.setField(gestures,"mask",1);
        View home=ReflectionHelpers.getField(app,"home");home.setVisibility(View.GONE);
        android.graphics.SurfaceTexture texture=new android.graphics.SurfaceTexture(false);
        Surface surface=new Surface(texture){@Override public boolean isValid(){return true;}};
        app.surface=surface;
        app.socket=new java.net.Socket(){
            @Override public boolean isConnected(){return true;}
            @Override public int getPort(){return 41124;}
        };
        ReflectionHelpers.setField(app,"renderedEpoch",app.sequence);
        assertTrue(app.usbRendered());
        assertTrue(app.canAdjustGestures());
        assertEquals(36,usbQuery(app,"CHECK_GESTURES",41124));
        NativeTouch trial=new NativeTouch(app,"test");
        app.trial=trial;
        ReflectionHelpers.setField(trial,"status",NativeTouch.PICK);
        android.app.AlertDialog chooser=new android.app.AlertDialog.Builder(app).setTitle("Picker").show();
        ReflectionHelpers.setField(trial,"dialog",chooser);
        owner.windowFocusChanged(false);
        View decor=chooser.getWindow().getDecorView();
        Object impl=ReflectionHelpers.callInstanceMethod(decor,"getViewRootImpl");
        org.robolectric.shadows.ShadowViewRootImpl root=org.robolectric.shadow.api.Shadow.extract(impl);
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
        root.callWindowFocusChanged(true);Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
        assertTrue("valid session",trial.current());
        assertTrue("dialog shown",chooser.isShowing());
        assertTrue("decor attached",decor.isAttachedToWindow());
        assertTrue("decor shown",decor.isShown());
        assertTrue("decor focused",decor.hasWindowFocus());
        assertTrue(trial.pickerFocused());
        assertTrue(app.canKeepPickerLease());
        assertFalse(app.canAdjustGestures());
        assertFalse(app.touchReady());
        assertEquals(37,usbQuery(app,"CHECK_GESTURES",41124));
        assertEquals(0,usbQuery(app,"CHECK_GESTURES",41125));
        assertEquals(0,usbQuery(app,"CHECK_USB",41124));
        app.foreground=false;assertFalse(app.canKeepPickerLease());app.foreground=true;
        app.sequence++;assertFalse(app.canKeepPickerLease());app.sequence--;
        ReflectionHelpers.setField(trial,"status",NativeTouch.CONNECTING);
        assertFalse(app.canKeepPickerLease());
        ReflectionHelpers.setField(trial,"status",NativeTouch.PICK);
        root.callWindowFocusChanged(false);Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();assertFalse(app.canKeepPickerLease());
        root.callWindowFocusChanged(true);Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();assertTrue(app.canKeepPickerLease());
        chooser.dismiss();assertFalse(app.canKeepPickerLease());
        assertEquals(0,usbQuery(app,"CHECK_GESTURES",41124));
        owner.pause().stop().destroy();
        surface.release();texture.release();
    }
    @Test public void rebuildAfterUsbToWifi() throws Exception {
        LanPairStore store=new LanPairStore(RuntimeEnvironment.getApplication());
        String id=rememberMac(store);
        android.content.Intent original=cable(41125).putExtra("computer_id",id).putExtra("max_fps",60);
        ActivityController<DisplayActivity> owner=Robolectric.buildActivity(DisplayActivity.class,original).create();
        DisplayActivity app=foregroundViewer(owner);
        assertEquals(41125,app.port);
        PanelProfile panel=ReflectionHelpers.getField(app,"panel");
        app.width=panel.width;app.height=panel.height;
        android.graphics.SurfaceTexture texture=new android.graphics.SurfaceTexture(false);
        Surface surface=new Surface(texture){@Override public boolean isValid(){return true;}};
        app.surface=surface;
        Relaunch session;
        try(java.net.Socket link=javax.net.ssl.SSLSocketFactory.getDefault().createSocket()){
            assertTrue(app.reserveLan(link));
            app.lanAccepted(link,true);
            assertEquals(0,app.port);
            assertFalse(app.getIntent().hasExtra("port"));
            assertTrue(app.isWireless());
            session=new Relaunch(owner);
        }finally{surface.release();texture.release();}
        for(boolean sameProcess:new boolean[]{true,false}){
            ActivityController<DisplayActivity> fresh=session.rebuild(original,sameProcess);
            DisplayActivity viewer=fresh.get();
            assertEquals(0,viewer.port);
            assertFalse(viewer.getIntent().hasExtra("port"));
            assertTrue(viewer.isWireless());
            assertFalse((boolean)ReflectionHelpers.getField(viewer,"disconnected"));
            assertNull(viewer.trial);
            fresh.destroy();
        }
        String different=rememberMac(store);
        assertNotEquals(id,different);
        ActivityController<DisplayActivity> changed=session.rebuild(original,true);
        assertEquals(0,changed.get().port);
        assertTrue((boolean)ReflectionHelpers.getField(changed.get(),"disconnected"));
        changed.destroy();
    }
    @Test public void currentUsbOnlyDuringForegroundRebuild() throws Exception {
        LanPairStore store=new LanPairStore(RuntimeEnvironment.getApplication());
        String id=rememberMac(store);
        android.content.Intent original=cable(42122).putExtra("computer_id",id);
        ActivityController<DisplayActivity> owner=Robolectric.buildActivity(DisplayActivity.class,original).create();
        DisplayActivity app=foregroundViewer(owner);
        assertEquals(42122,app.port);
        // The ActivityManager may continue to deliver the original cable.
        // The newer, accepted cable must win even before its first frame.
        app.onNewIntent(new android.content.Intent().putExtra("port",42122)
            .putExtra("touch_trial","bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"));
        PanelProfile panel=ReflectionHelpers.getField(app,"panel");
        app.width=panel.width;app.height=panel.height;
        android.graphics.SurfaceTexture texture=new android.graphics.SurfaceTexture(false);
        Surface surface=new Surface(texture){@Override public boolean isValid(){return true;}};
        app.surface=surface;
        try(java.net.Socket link=javax.net.ssl.SSLSocketFactory.getDefault().createSocket()){
            assertTrue(app.reserveLan(link));
            app.lanAccepted(link,true);
            // Simulate only the already authenticated reader and its rendered
            // frame. The return and subsequent rebuild use real Activity methods.
            ReflectionHelpers.setField(app,"incoming",null);
            app.socket=link;app.writer=new java.io.DataOutputStream(new java.io.ByteArrayOutputStream());
            app.showing=true;app.sequence=47;
            ReflectionHelpers.setField(app,"renderedEpoch",47);
            ((TabletHome)ReflectionHelpers.getField(app,"home")).connected();
            assertFalse(app.acceptWiredReturn(link,46,42123,90));
            assertTrue(app.acceptWiredReturn(link,47,42123,90));
            assertFalse(app.isWireless());
            assertEquals(42123,app.port);
            app.writer=null;app.socket=null;
        }finally{surface.release();texture.release();}
        Relaunch session=new Relaunch(owner);
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idleFor(4,java.util.concurrent.TimeUnit.SECONDS);
        ActivityController<DisplayActivity> next=session.rebuild(original,true);
        assertEquals(0,next.get().port);
        DisplayActivity resumed=foregroundViewer(next);
        assertEquals(42123,resumed.port);
        assertEquals(90,(int)ReflectionHelpers.getField(resumed,"limit"));
        assertNull(resumed.trial);
        assertFalse(resumed.getIntent().hasExtra("touch_trial"));
        Relaunch again=new Relaunch(next);
        ActivityController<DisplayActivity> lost=again.rebuild(original,false);
        assertEquals(0,foregroundViewer(lost).port);
        lost.pause().stop().destroy();
        // Four seconds plus three seconds must exhaust the one six second
        // continuation. A second configuration change cannot extend its life.
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idleFor(3,java.util.concurrent.TimeUnit.SECONDS);
        ActivityController<DisplayActivity> stale=again.rebuild(original,true);
        assertEquals(0,foregroundViewer(stale).port);
        stale.pause().stop().destroy();
    }
    @Test public void rebuildingDuringLockOrInBackgroundDoesNotDial(){
        android.content.Intent first=cable(42127);
        for(boolean lock:new boolean[]{false,true}){
            ActivityController<DisplayActivity> owner=Robolectric.buildActivity(DisplayActivity.class,first).create();
            DisplayActivity app=foregroundViewer(owner);
            assertTrue((boolean)ReflectionHelpers.getField(app,"mayOpenUsb"));
            org.robolectric.shadows.ShadowKeyguardManager guard=Shadows.shadowOf(
                app.getSystemService(android.app.KeyguardManager.class));
            if(lock)guard.setKeyguardLocked(true);
            owner.pause().stop();
            assertFalse((boolean)ReflectionHelpers.getField(app,"mayOpenUsb"));
            android.os.Bundle saved=new android.os.Bundle();
            owner.saveInstanceState(saved);
            assertEquals("",app.onRetainNonConfigurationInstance());
            owner.destroy();
            ActivityController<DisplayActivity> next=Robolectric.buildActivity(DisplayActivity.class,first).create(saved);
            DisplayActivity restored=foregroundViewer(next);
            assertEquals(0,restored.port);
            if(lock){
                assertFalse((boolean)ReflectionHelpers.getField(restored,"mayOpenUsb"));
                guard.setKeyguardLocked(false);
                restored.onWindowFocusChanged(true);
                assertEquals(0,restored.port);
            }
            next.pause().stop().destroy();
        }
    }
    @Test public void manualDisconnectRemainsDisconnectedAfterRebuild() throws Exception {
        LanPairStore store=new LanPairStore(RuntimeEnvironment.getApplication());
        String id=rememberMac(store);
        android.content.Intent original=cable(42129).putExtra("computer_id",id);
        ActivityController<DisplayActivity> owner=Robolectric.buildActivity(DisplayActivity.class,original).create();
        DisplayActivity app=foregroundViewer(owner);
        TabletHome home=ReflectionHelpers.getField(app,"home");
        assertEquals(42129,app.port);
        app.showing=true;home.connected();app.onBackPressed();
        click(home,"断开并选择电脑");
        Relaunch session=new Relaunch(owner);
        for(boolean sameProcess:new boolean[]{true,false}){
            ActivityController<DisplayActivity> next=session.rebuild(original,sameProcess);
            DisplayActivity rebuilt=foregroundViewer(next);
            assertEquals(0,rebuilt.port);
            assertTrue((boolean)ReflectionHelpers.getField(rebuilt,"disconnected"));
            LanEndpoint endpoint=ReflectionHelpers.getField(rebuilt,"lan");
            assertFalse((boolean)ReflectionHelpers.getField(endpoint,"requested"));
            assertEquals(id,store.snapshot().selectedId());
            next.pause().stop().destroy();
        }
    }
    @Test public void rotationAndFontChangeCannotReplayPreviousCable() throws Exception {
        LanPairStore store=new LanPairStore(RuntimeEnvironment.getApplication());
        rememberMac(store);
        android.content.Intent original=cable(42131);
        ActivityController<DisplayActivity> owner=Robolectric.buildActivity(DisplayActivity.class,original).create();
        DisplayActivity app=foregroundViewer(owner);
        assertTrue(app.awaitingUSB(42131));
        // Orientation and size changes belong to the existing Activity.
        android.content.res.Configuration portrait=new android.content.res.Configuration(
            app.getResources().getConfiguration());
        portrait.orientation=android.content.res.Configuration.ORIENTATION_PORTRAIT;
        portrait.screenHeightDp=928;portrait.screenWidthDp=580;
        owner.configurationChange(portrait);
        assertSame(app,owner.get());
        assertTrue(app.awaitingUSB(42131));
        ReflectionHelpers.setField(app,"disconnected",true);
        app.cancelWaitingUSB(42131);
        // Font scale is deliberately not claimed by configChanges. Have the
        // framework relaunch with an original, stale USB ActivityRecord.
        app.setIntent(original);
        android.content.res.Configuration font=new android.content.res.Configuration(portrait);
        font.fontScale=1.2f;
        owner.configurationChange(font);
        DisplayActivity recreated=owner.get();
        assertNotSame(app,recreated);
        assertEquals(0,recreated.port);assertFalse(recreated.awaitingUSB(42131));
        assertFalse(recreated.getIntent().hasExtra("port"));
        owner.pause().stop().destroy();
    }
    @Test public void noUsbReplayAfterRefusalOrHistory() throws Exception {
        LanPairStore store=new LanPairStore(RuntimeEnvironment.getApplication());
        rememberMac(store);
        android.content.Intent original=cable(42222);
        ActivityController<DisplayActivity> owner=Robolectric.buildActivity(DisplayActivity.class,original).create();
        DisplayActivity app=foregroundViewer(owner);
        assertTrue(app.awaitingUSB(42222));
        Relaunch session=new Relaunch(owner);
        ActivityController<DisplayActivity> next=session.rebuild(original,true);
        assertFalse(next.get().awaitingUSB(42222));
        assertEquals(0,next.get().port);
        assertTrue((boolean)ReflectionHelpers.getField(next.get(),"disconnected"));
        next.destroy();
        for(android.content.Intent stale:new android.content.Intent[]{
                cable(42223).addFlags(android.content.Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY),
                cable(42224).putExtra("touch_trial","bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")}){
            ActivityController<DisplayActivity> cold=Robolectric.buildActivity(DisplayActivity.class,stale).create();
            assertEquals(0,cold.get().port);assertNull(cold.get().trial);
            assertFalse(cold.get().awaitingUSB(stale.getIntExtra("port",0)));
            cold.destroy();
        }
    }
    @Test public void waitingForUSB() throws Exception {
        LanPairStore store=new LanPairStore(RuntimeEnvironment.getApplication());
        String before=rememberMac(store);
        assertFalse(before.isEmpty());
        org.robolectric.android.controller.ActivityController<DisplayActivity> runner=
                Robolectric.buildActivity(DisplayActivity.class,cable(41120));
        DisplayActivity app=runner.create().start().resume().visible().get();
        runner.windowFocusChanged(true);
        org.robolectric.shadows.ShadowLooper clock=Shadows.shadowOf(android.os.Looper.getMainLooper());
        clock.idle();
        View root=app.findViewById(android.R.id.content);
        // Keep the production receiver from opening any socket during this UI-only test.
        app.width=app.height=0;
        assertTrue(app.awaitingUSB(41120));
        assertFalse(app.awaitingUSB(41121));
        app.cancelWaitingUSB(41121);
        clock.idleFor(10,java.util.concurrent.TimeUnit.SECONDS);
        assertTrue(app.awaitingUSB(41120));
        app.onNewIntent(cable(41121));
        assertTrue(app.awaitingUSB(41120));
        assertFalse(app.awaitingUSB(41121));
        click(root,"保留当前选择");
        assertFalse(app.awaitingUSB(41120));
        assertEquals(before,store.snapshot().selectedId());
        app.onNewIntent(cable(41121));
        assertTrue(app.awaitingUSB(41121));
        app.cancelWaitingUSB(41121);
        assertFalse(app.awaitingUSB(41121));
        app.onNewIntent(cable(41122));
        assertTrue(app.awaitingUSB(41122));
        clock.idleFor(44,java.util.concurrent.TimeUnit.SECONDS);
        assertTrue(app.awaitingUSB(41122));
        clock.idleFor(1,java.util.concurrent.TimeUnit.SECONDS);
        assertFalse(app.awaitingUSB(41122));
        app.onNewIntent(cable(41123));
        assertTrue(app.awaitingUSB(41123));
        app.onBackPressed();
        assertFalse(app.awaitingUSB(41123));
        app.onNewIntent(cable(41124));
        clock.idleFor(10,java.util.concurrent.TimeUnit.SECONDS);
        assertTrue(app.awaitingUSB(41124));
        app.width=app.height=0;
        click(root,"切换到 USB");
        assertEquals(41124,app.port);
        assertFalse(app.awaitingUSB(41124));
        app.cancelWaitingUSB(41124);
        assertEquals(41124,app.port);
        assertEquals(before,store.snapshot().selectedId());
        runner.pause().stop().destroy();
    }
    @Test public void explicitDisconnect() throws Exception {
        org.robolectric.android.controller.ActivityController<DisplayActivity> runner=Robolectric.buildActivity(DisplayActivity.class);
        DisplayActivity app=runner.create().start().resume().visible().get();
        runner.windowFocusChanged(true);
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
        TabletHome home=org.robolectric.util.ReflectionHelpers.getField(app,"home");
        GestureInput gestures=org.robolectric.util.ReflectionHelpers.getField(app,"gestures");
        java.io.ByteArrayOutputStream bytes=new java.io.ByteArrayOutputStream();
        java.util.concurrent.CountDownLatch sent=new java.util.concurrent.CountDownLatch(1);
        java.util.concurrent.atomic.AtomicBoolean expectedWake=new java.util.concurrent.atomic.AtomicBoolean(false);
        java.io.DataOutputStream target=new java.io.DataOutputStream(bytes){
            @Override public void flush()throws java.io.IOException{super.flush();sent.countDown();}
        };
        try(java.net.Socket link=javax.net.ssl.SSLSocketFactory.getDefault().createSocket()){
            LanScreenLock notice=new LanScreenLock(link,target,app.outputLock,app.ui::postDelayed,()->{
                try{link.close();}catch(java.io.IOException ignored){}
            },id->expectedWake.set(true));
            app.writer=target;app.socket=link;app.alive=true;app.showing=true;app.sequence=23;
            org.robolectric.util.ReflectionHelpers.setField(app,"lockNotice",notice);
            org.robolectric.util.ReflectionHelpers.setField(app,"wireless",true);
            org.robolectric.util.ReflectionHelpers.setField(app,"renderedEpoch",23);
            gestures.notice(23,8191,0,0);
            home.connected();
            assertTrue(app.wirelessRendered(23));
            app.onBackPressed();
            assertTrue(app.controlsVisible());assertNotNull(find(home,"平板手势与检测"));
            click(home,"断开并选择电脑");
            assertTrue(notice.ending());
            assertTrue(sent.await(2,java.util.concurrent.TimeUnit.SECONDS));
            synchronized(app.outputLock){assertArrayEquals(new byte[]{15,0,0,0,0},bytes.toByteArray());}
            assertFalse(expectedWake.get());
            assertFalse(app.showing);
            assertNotNull(find(home,"连接第一台电脑"));
            app.writer=null;app.socket=null;
        }
        runner.pause().stop().destroy();
    }
    @Test public void disconnectedActivity()throws Exception{
        org.robolectric.android.controller.ActivityController<DisplayActivity> runner=Robolectric.buildActivity(DisplayActivity.class);
        DisplayActivity app=runner.create().start().resume().visible().get();
        runner.windowFocusChanged(true);
        assertTrue(app.foreground);
        assertFalse(DisplayActivity.displayBusy());
        assertTrue(app.controlsVisible());
        assertFalse(app.touchReady());
        assertFalse(app.usbVideo());
        assertEquals(0,app.port);
        View content=app.findViewById(android.R.id.content);
        assertNotNull(find(content,"连接第一台电脑"));
        click(content,"添加电脑");
        assertNotNull(find(content,"无线配对"));
        click(content,"通过 USB 连接");
        assertNotNull(find(content,"返回设备首页"));
        app.onBackPressed();
        assertNotNull(find(content,"无线配对"));
        app.onBackPressed();
        click(content,"设置");
        assertNotNull(find(content,"清除直触记录…"));
        app.onBackPressed();
        runner.pause().stop().destroy();
        assertFalse(DisplayActivity.displayBusy());
    }
    @Test public void airReceiverLayout() throws Exception {
        org.robolectric.android.controller.ActivityController<AirActivity> owner=Robolectric.buildActivity(AirActivity.class);
        AirActivity page=owner.create().get();
        View content=page.findViewById(android.R.id.content);
        shot(content,"air",1856,1160);
        assertNotNull(find(content,"开源许可"));
        page.ready("MorkSidePad - Android");
        shot(content,"air-ready",1856,1160);
        assertNotNull(find(content,"MorkSidePad - Android"));
        owner.destroy();
    }
    @Test public void drawing() throws Exception{
        org.robolectric.android.controller.ActivityController<Activity> owner=Robolectric.buildActivity(Activity.class);
        Activity a=owner.setup().get();
        List<String> calls=new ArrayList<>();
        TabletHome t=new TabletHome(a,(event,id,value)->calls.add(event+" "+id+" "+value));
        a.setContentView(t);
        String id="D11D0AF31123", other="CADDC9DF27C3";
        List<TabletHome.Computer> peers=Arrays.asList(new TabletHome.Computer(id,"MacBook Air"),new TabletHome.Computer(other,"MacBook Pro"));
        t.values(peers,id,true,true,true,"Xiaomi Pad 6 Pro   ·   2880 × 1800   ·   60 / 90 / 120 / 144 Hz");
        shot(t,"home",1856,1160);
        click(t,"连接 MacBook Air");assertEquals("SELECT "+id+" ",calls.get(0));
        click(t,"管理 MacBook Pro");shot(t,"manage",1856,1160);
        click(t,"移除无线配对");shot(t,"remove",1856,1160);
        click(t,"取消");t.back();
        click(t,"添加电脑");shot(t,"add",1856,1160);
        click(t,"无线配对");shot(t,"pair",1856,1160);
        assertTrue(t.pairingPage()&&t.protectedPage());
        assertEquals("PAIR  ",calls.get(1));
        t.back();assertEquals("CANCEL_PAIR  ",calls.get(2));t.back();
        click(t,"设置");shot(t,"settings",1856,1160);
        assertTrue(t.protectedPage()&&t.editingSettings());
        visibleSwitch(toggle(t,"允许触控"),true);
        click(t,"允许触控");assertEquals("TOUCH  false",calls.get(3));
        visibleSwitch(toggle(t,"允许触控"),false);t.back();
        shot(t,"narrow",750,1340);shot(t,"tiny",560,960);
        t.values(new ArrayList<>(),"",true,true,true,"");
        shot(t,"empty",1856,1160);
        click(t,"接收 AirPlay");assertEquals("AIRPLAY  ",calls.get(4));
        t.waiting("正在等待 MacBook Air 连接…");shot(t,"wait",1856,1160);
        t.connected();assertEquals(View.GONE,t.getVisibility());
        t.session("无线 · 2560 × 1600 · 120 Hz",true);shot(t,"session",1856,1160);
        click(t,"平板手势与检测");assertEquals("GESTURES  ",calls.get(5));
        t.session("USB · 1920 × 1200 · 60 Hz",false);
        assertNull(find(t,"平板手势与检测"));
        t.back();assertEquals("CONTINUE  ",calls.get(6));
        t.incomingUsb("另一台电脑正在请求连接，当前会话将暂停。");shot(t,"switch",1856,1160);
        t.back();assertEquals("REJECT_USB  ",calls.get(7));
        owner.pause().stop().destroy();
    }
}

