package local.padside.touch;

import java.io.*;
import java.net.InetAddress;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;

/**
 * The same client message writer and production reader over in-memory pipes.
 * No sockets, Android services, persistent keys or certificates are used.
 * This checks framing only. The AVD run independently exercises actual TLS.
 */
final class PeerEnvelopeCheck {
    private static final int PORT = 43210;
    private static final byte[] PIN = new byte[32];
    private static final InetAddress ADDRESS;
    static {
        new SecureRandom().nextBytes(PIN);
        try { ADDRESS = InetAddress.getByAddress(new byte[]{10, 0, 2, 16}); }
        catch (IOException impossible) { throw new AssertionError(); }
    }

    private static void check(boolean ok) {
        if (!ok) throw new AssertionError();
    }
    private interface Endpoint {
        boolean run(DataInputStream in, DataOutputStream out) throws Exception;
    }
    private static void exchange(boolean expected, Endpoint tablet, Endpoint client) throws Exception {
        PipedInputStream toTablet = new PipedInputStream();
        PipedInputStream toClient = new PipedInputStream();
        PipedOutputStream fromTablet = new PipedOutputStream(toClient);
        FutureTask<Boolean> response = new FutureTask<>(() -> {
            try (DataInputStream in = new DataInputStream(toTablet);
                 DataOutputStream out = new DataOutputStream(fromTablet)) {
                return tablet.run(in, out);
            }
        });
        // Connect both directions before either side starts reading.
        DataOutputStream toReceiver = new DataOutputStream(new PipedOutputStream(toTablet));
        Thread worker = new Thread(response);
        worker.setDaemon(true);
        worker.start();
        try (DataInputStream in = new DataInputStream(toClient);
             DataOutputStream out = toReceiver) {
            check(client.run(in, out) == expected);
            check(response.get(3, TimeUnit.SECONDS) == expected);
        }
    }
    private static byte[] challenge(DataInputStream in) throws IOException {
        byte[] value = new byte[36];
        in.readFully(value);
        return value;
    }
    private static final class Cancel extends IOException {}
    private static void pair(LanPairHosts known, AvdLanPeer.Computer mac, boolean accept) throws Exception {
        String[] shown = new String[1];
        exchange(accept, (in, out) -> {
            try {
                LanPairProtocol.Accepted approved = LanPairProtocol.pair(in, out, PIN,
                    new LanPairProtocol.Consent() {
                        @Override public void display(String id, String comparison) {
                            check(id.startsWith(mac.shortId));
                            shown[0] = comparison.replace(" ", "");
                        }
                        @Override public void awaitConfirmation() throws IOException {
                            if (!accept) throw new Cancel();
                        }
                    });
                check(approved.family == mac.family && Arrays.equals(approved.point, mac.point));
                check(known.remember(approved.point, approved.family));
                out.write(LanPairProtocol.receipt(PIN, ADDRESS, PORT, "Test AVD"));
                out.flush();
                return true;
            } catch (Cancel declined) { return false; }
        }, (in, out) -> {
            byte[] transcript = mac.offer(challenge(in), PIN, in, out);
            ByteArrayOutputStream discarded = new ByteArrayOutputStream();
            String changed = (shown[0].startsWith("A") ? "B" : "A") + shown[0].substring(1);
            try {
                mac.approve(transcript, "ALLOW " + changed, new DataOutputStream(discarded));
                throw new AssertionError();
            } catch (IOException mismatch) { check(discarded.size() == 0); }
            boolean allow = mac.approve(transcript, (accept ? "ALLOW " : "DECLINE ") + shown[0], out);
            return mac.finish(allow, PIN, ADDRESS, PORT, in, out);
        });
    }
    private static void ping(LanPairHosts known, AvdLanPeer.Computer mac, boolean expected) throws Exception {
        exchange(expected, (in, out) -> {
            var current = LanProtocol.publicKey(LanPairHosts.decode(known.selectedKey()));
            try { return LanProtocol.authorize(current, in, out) == LanProtocol.PING; }
            catch (GeneralSecurityException denied) { return false; }
        }, (in, out) -> mac.command(LanProtocol.PING, challenge(in), in, out));
    }
    public static void main(String[] args) throws Exception {
        if (args.length == 1) new VideoCard(args[0]).check();
        var a = new AvdLanPeer.Computer(1);
        var b = new AvdLanPeer.Computer(3);
        var known = new LanPairHosts(null, null);
        pair(known, a, true);
        ping(known, a, true);
        ping(known, b, false);
        pair(known, b, false);
        check(known.entries().size() == 1);
        ping(known, a, true);
        ping(known, b, false);
        pair(known, b, true);
        for (var selected : new AvdLanPeer.Computer[]{b, a, b}) {
            known = new LanPairHosts(known.records(), known.selectedKey());
            check(known.entries().size() == 2 && known.selectedId().startsWith(selected.shortId));
            ping(known, selected, true);
            var other = selected == a ? b : a;
            ping(known, other, false);
            check(known.select(LanPairHosts.identifier(other.point)));
        }
    }
}
