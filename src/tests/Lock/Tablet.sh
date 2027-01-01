#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
jdk=tools/touch-sdk/jdk/Contents/Home/bin
out=build/lock-tablet
mkdir -p "$out"
# Exercise the Activity's actual power, keyguard and socket-close gates on the JVM.
{
    echo 'package local.padside.touch; import java.net.Socket; class Gate extends Tablet.Host {'
    sed -n '/^    private boolean screenLocked()/,/^    }/p; /^    private void pauseVideo(/,/^    }/p; /^    private boolean ending(/,/^    }/p; /^    void close()/,/^    }/p' src/tablet/DisplayActivity.java | sed 's/private void pauseVideo/void pauseVideo/;s/private boolean ending/boolean ending/'
    sed -n '/^    boolean screenUnlocked()/,/^    }/p; /^    private boolean canReceiveLan()/,/^    }/p; /^    boolean canResumeLan(/,/^    }/p; /^    boolean reserveLan(/,/^    }/p; /^    void releaseLan(/,/^    }/p' src/tablet/DisplayActivity.java
    sed -n '/^    boolean canReturnLan()/,/^    }/p; /^    boolean bringBackLan()/,/^    }/p; /^    void disableNextResume()/,/^    }/p' src/tablet/DisplayActivity.java | sed 's/android.os.Build.VERSION.SDK_INT/sdk/'
    echo '}'
} > "$out/Gate.java"
{
    echo 'package local.padside.touch; import java.net.Socket; class WiredGate extends TabletWired.Host {'
    sed -n '/^    boolean acceptWiredReturn(/,/^    }/p; /^    boolean wirelessRendered(/,/^    }/p; /^    private boolean finishUSB(/,/^    }/p' src/tablet/DisplayActivity.java | sed 's/private boolean finishUSB/boolean finishUSB/'
    echo '}'
} > "$out/WiredGate.java"
{
    echo 'package local.padside.touch; import java.io.*; import java.util.function.*; import java.util.concurrent.*; import javax.net.ssl.SSLSocket;'
    echo 'class Receiver extends TabletResume.Listener {'
    echo '    Attempt current=new Attempt(null,false);'
    echo '    Attempt adding; Object prompt;'
    sed -n '/^    private void abortReturn()/,/^    }/p' src/tablet/LanEndpoint.java
    echo '    void cancel(){current=null;adding=null;prompt=null;}'
    sed -n '/^    boolean pairing()/p; /^    private void lostForeground()/,/^    }/p' src/tablet/LanEndpoint.java
    echo '    final Runnable reopen=()->{};'
    echo '    final Executor worker=Runnable::run;'
    sed -n '/^    private final Runnable expire=/p; /^    private final Runnable cancelWake=/,/^    private final ViewTreeObserver.OnWindowFocusChangeListener/{ /ViewTreeObserver/!p; }' src/tablet/LanEndpoint.java
    echo '    class Attempt extends Channel implements Runnable {'
    echo '        public void run(){refreshResume();}'
    sed -n '/^        private final boolean returnOnly;/,/^        private boolean active()/p; /^        void showResume(/,/^        }/p; /^        void hideResume(/,/^        }/p; /^        private boolean canResume(/,/^        }/p; /^        private void awaitViewer(/,/^        }/p; /^        private boolean broughtBack;/p; /^        private boolean reserve(/,/^        }/p' src/tablet/LanEndpoint.java | sed 's/private boolean reserve/boolean reserve/; s/private final boolean returnOnly/final boolean returnOnly/'
    echo '    } }'
} > "$out/Receiver.java"
"$jdk/javac" --release 8 -encoding UTF-8 -d "$out" src/tablet/{LanProtocol,LanScreenLock,LanResume,ProjectionLease,PanelProfile}.java \
    src/tests/Lock/Tablet{,Resume,Return,Wired}.java "$out"/{Gate,Receiver,WiredGate}.java
leases=$(mktemp -d "$out/leases.XXXXXXXX")
trap 'rm -rf "$leases"' EXIT
"$jdk/java" -Dmork.leases="$leases" -cp "$out" local.padside.touch.Tablet
