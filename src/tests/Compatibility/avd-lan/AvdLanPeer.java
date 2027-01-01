package local.padside.touch;

import java.io.BufferedReader;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.EOFException;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.InterfaceAddress;
import java.net.NetworkInterface;
import java.net.Socket;
import java.net.SocketException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.Signature;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECParameterSpec;
import java.util.Arrays;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;
import javax.security.auth.x500.X500Principal;

/**
 * Test peer for a second dedicated emulator. No Android app permissions,
 * persistent keys, host network sockets, discovery, or USB pairing protocol.
 * The controller supplies the comparison over stdin. Never echo it.
 */
public final class AvdLanPeer {
    private static final X500Principal SUBJECT = new X500Principal("CN=PadSide");
    // app_process may redirect System.out to the Android log. Replies belong
    // exclusively on the private controller pipe.
    private static final PrintWriter PIPE = new PrintWriter(new FileOutputStream(FileDescriptor.out), true);
    private final BufferedReader control = new BufferedReader(
        new InputStreamReader(System.in, StandardCharsets.US_ASCII));
    private final InetAddress local, receiver;
    private final Computer air = new Computer(1), mini = new Computer(3);
    private VideoCard videoCard;
    private int approvedPort;
    private byte[] approvedPin;
    private String stage = "init";

    private static void require(boolean valid) throws IOException {
        if (!valid) throw new IOException();
    }
    private static int word(String code) {
        return ByteBuffer.wrap(code.getBytes(StandardCharsets.US_ASCII)).getInt();
    }
    private static byte[] sha256(byte[] input) throws GeneralSecurityException {
        return MessageDigest.getInstance("SHA-256").digest(input);
    }
    private static byte[] read(DataInputStream in, int size) throws IOException {
        byte[] result = new byte[size];
        in.readFully(result);
        return result;
    }
    private static void reply(String status) {
        PIPE.println(status);
    }
    private static InetAddress guest(String numeric) throws IOException {
        String prefix = "10.0.2.";
        require(numeric.startsWith(prefix) && numeric.length() <= 10);
        int last = Integer.parseInt(numeric.substring(prefix.length()));
        require(last >= 16 && last <= 254 && numeric.equals(prefix + last));
        return InetAddress.getByAddress(new byte[]{10, 0, 2, (byte)last});
    }
    private void validateGuest() throws IOException {
        NetworkInterface nic = NetworkInterface.getByName("wlan0");
        require(nic != null && nic.isUp() && !nic.isLoopback());
        for (InterfaceAddress entry : nic.getInterfaceAddresses()) {
            if (entry.getAddress().equals(local) && entry.getNetworkPrefixLength() == 24 &&
                    LanProtocol.peer(local, 24, receiver)) return;
        }
        throw new IOException();
    }
    private AvdLanPeer(String source, String target) throws Exception {
        local = guest(source);
        receiver = guest(target);
        require(!air.shortId.equals(mini.shortId) && LanProtocol.peer(local, 24, receiver));
    }
    static final class Computer {
        final int family;
        final KeyPair keys;
        final byte[] point;
        final String shortId;
        Computer(int family) throws Exception {
            this.family = family;
            KeyPairGenerator generator = KeyPairGenerator.getInstance("EC");
            generator.initialize(new ECGenParameterSpec("secp256r1"));
            keys = generator.generateKeyPair();
            byte[] encoded = keys.getPublic().getEncoded();
            point = Arrays.copyOfRange(encoded, encoded.length - 65, encoded.length);
            require(Arrays.equals(encoded, LanProtocol.publicKey(point).getEncoded()));
            shortId = LanPairHosts.identifier(point).substring(0, 6);
        }
        private void prove(byte[] transcript, DataOutputStream out) throws Exception {
            Signature signature = Signature.getInstance("SHA256withECDSA");
            signature.initSign(keys.getPrivate());
            signature.update(transcript);
            byte[] bytes = signature.sign();
            require(bytes.length >= 8 && bytes.length <= 72);
            out.writeShort(bytes.length);
            out.write(bytes);
            out.flush();
        }
        byte[] offer(byte[] nonce, byte[] pin, DataInputStream in, DataOutputStream out) throws Exception {
            byte[] transcript = LanPairProtocol.transcript(nonce, pin, point);
            out.writeInt(word("MSE1"));
            out.write(point);
            out.flush();
            require(in.readInt() == word("CMP1"));
            return transcript;
        }
        boolean approve(byte[] transcript, String answer, DataOutputStream out) throws Exception {
            String expected = LanPairProtocol.comparison(transcript).replace(" ", "");
            require(answer != null && answer.matches("(ALLOW|DECLINE) [A-F0-9]{16}") &&
                    answer.substring(answer.indexOf(' ') + 1).equals(expected));
            out.writeInt(word("MOK1"));
            prove(transcript, out);
            return answer.startsWith("ALLOW ");
        }
        boolean finish(boolean allow, byte[] pin, InetAddress receiver, int port,
                DataInputStream in, DataOutputStream out) throws IOException {
            boolean approved = acknowledged(in, "ACK1");
            require(approved == allow);
            if (!approved) return false;
            out.writeInt(word("SYN1"));
            out.writeByte(family);
            out.flush();
            require(in.readInt() == word("PAD1"));
            require(MessageDigest.isEqual(pin, read(in, 32)));
            require(Arrays.equals(receiver.getAddress(), read(in, 4)));
            require(in.readUnsignedShort() == port);
            int labelLength = in.readUnsignedByte();
            require(labelLength > 0 && labelLength <= 64);
            read(in, labelLength);
            return true;
        }
        boolean command(int command, byte[] challenge, DataInputStream in, DataOutputStream out) throws Exception {
            require(command == LanProtocol.PING || command == LanProtocol.VIDEO);
            require(challenge.length == 36 && ByteBuffer.wrap(challenge).getInt() == word("PSW1"));
            prove(challenge, out);
            if (!acknowledged(in, "OK01")) return false;
            out.writeByte(command);
            out.flush();
            require(in.readUnsignedByte() == command);
            return true;
        }
    }

    // The real tablet presents its own self-signed P-256 identity. Require a
    // valid self-signature, a current date, that exact curve and the complete
    // stored SHA-256 pin, if present. For first pairing the interactive check
    // below binds the leaf to the approved transcript before any proof.
    private final class TabletTrust implements X509TrustManager {
        final byte[] expected;
        byte[] observed;
        TabletTrust(byte[] expected) { this.expected = expected; }
        @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
        @Override public void checkClientTrusted(X509Certificate[] chain, String kind)
                throws CertificateException { throw new CertificateException(); }
        @Override public void checkServerTrusted(X509Certificate[] chain, String kind)
                throws CertificateException {
            try {
                if (chain == null || chain.length != 1 || chain[0] == null) throw new CertificateException();
                X509Certificate leaf = chain[0];
                leaf.checkValidity();
                if (!SUBJECT.equals(leaf.getSubjectX500Principal()) ||
                        !SUBJECT.equals(leaf.getIssuerX500Principal()) ||
                        !(leaf.getPublicKey() instanceof ECPublicKey)) throw new CertificateException();
                ECParameterSpec reference = ((ECPublicKey)air.keys.getPublic()).getParams();
                ECParameterSpec group = ((ECPublicKey)leaf.getPublicKey()).getParams();
                if (!reference.getCurve().equals(group.getCurve()) ||
                        !reference.getGenerator().equals(group.getGenerator()) ||
                        !reference.getOrder().equals(group.getOrder()) ||
                        reference.getCofactor() != group.getCofactor()) throw new CertificateException();
                leaf.verify(leaf.getPublicKey());
                byte[] digest = sha256(leaf.getEncoded());
                if (expected != null && !MessageDigest.isEqual(expected, digest))
                    throw new CertificateException();
                observed = digest;
            } catch (GeneralSecurityException | RuntimeException invalid) {
                throw new CertificateException();
            }
        }
    }

    private void connect(Computer mac, int port, boolean enroll, boolean video) throws Exception {
        stage = "route";
        require(port > 1024 && port <= 65535 && (enroll || approvedPin != null));
        validateGuest();
        try (Socket raw = new Socket()) {
            raw.bind(new InetSocketAddress(local, 0));
            stage = "tcp";
            raw.connect(new InetSocketAddress(receiver, port), 3500);
            require(raw.getLocalAddress().equals(local) && raw.getInetAddress().equals(receiver));
            stage = "tls";
            TabletTrust trust = new TabletTrust(approvedPin);
            SSLContext context = SSLContext.getInstance("TLSv1.3");
            context.init(null, new TrustManager[]{trust}, null);
            try (SSLSocket tls = (SSLSocket)context.getSocketFactory().createSocket(
                    raw, receiver.getHostAddress(), port, true)) {
                tls.setEnabledProtocols(new String[]{"TLSv1.3"});
                tls.setSoTimeout(6000);
                tls.startHandshake();
                require("TLSv1.3".equals(tls.getSession().getProtocol()) && trust.observed != null &&
                    MessageDigest.isEqual(trust.observed,
                        sha256(tls.getSession().getPeerCertificates()[0].getEncoded())));
                DataInputStream in = new DataInputStream(tls.getInputStream());
                DataOutputStream out = new DataOutputStream(tls.getOutputStream());
                stage = "challenge";
                byte[] challenge = read(in, 36);
                validateGuest();
                if (enroll) {
                    tls.setSoTimeout(45000);
                    enroll(mac, port, trust.observed, challenge, in, out);
                } else if (video) {
                    stage = "video";
                    require(videoCard != null && mac.command(LanProtocol.VIDEO, challenge, in, out));
                    stage = "hello";
                    int rate = videoCard.hello(in);
                    stage = "render";
                    String result = videoCard.play(rate, in, out);
                    reply(result);
                } else {
                    stage = "ping";
                    reply(mac.command(LanProtocol.PING, challenge, in, out) ? "PONG" : "DENIED");
                }
            }
        }
    }
    // Only a close before the first acknowledgement byte counts as refusal.
    // A timeout, invalid certificate, truncated or malformed reply fails the test.
    private static boolean acknowledged(DataInputStream in, String code) throws IOException {
        int first;
        try { first = in.read(); }
        catch (EOFException | SocketException closed) { return false; }
        if (first < 0) return false;
        require(first == code.charAt(0));
        for (int index = 1; index < code.length(); ++index)
            require(in.readUnsignedByte() == code.charAt(index));
        return true;
    }
    private void enroll(Computer mac, int port, byte[] pin, byte[] nonce,
            DataInputStream in, DataOutputStream out) throws Exception {
        stage = "invite";
        byte[] transcript = mac.offer(nonce, pin, in, out);
        stage = "compare";
        reply("COMPARE");
        String answer = control.readLine();
        // Only the observer of the real foreground comparison may continue.
        validateGuest();
        boolean allow = mac.approve(transcript, answer, out);
        stage = "decision";
        reply("PROVED");
        if (!mac.finish(allow, pin, receiver, port, in, out)) { reply("DECLINED"); return; }
        approvedPort = port;
        approvedPin = pin;
        reply("PAIRED");
    }
    private void serve() throws Exception {
        validateGuest();
        reply("READY " + air.shortId + " " + mini.shortId);
        for (String line; (line = control.readLine()) != null; ) {
            stage = "command";
            if ("STOP".equals(line)) return;
            require(line.matches("PAIR [AB] [0-9]{4,5}|PING [AB]|VIDEO [AB]"));
            Computer mac = line.split(" ")[1].equals("A") ? air : mini;
            if (line.startsWith("PAIR ")) {
                connect(mac, Integer.parseInt(line.substring(7)), true, false);
            } else if (line.startsWith("VIDEO ")) {
                connect(mac, approvedPort, false, true);
            } else {
                try { connect(mac, approvedPort, false, false); }
                catch (java.net.ConnectException | java.net.SocketTimeoutException absent) {
                    if (!"tcp".equals(stage)) throw absent;
                    reply("NOT_LISTENING");
                }
            }
        }
    }
    public static void main(String[] args) {
        AvdLanPeer test = null;
        try {
            require(args.length == 2 || args.length == 3);
            test = new AvdLanPeer(args[0], args[1]);
            if (args.length == 3) {
                require(args[2].matches("/data/local/tmp/mork-peer-[0-9a-f]{18}/pattern[.]bin"));
                test.videoCard = new VideoCard(args[2]);
            }
            test.serve();
        } catch (Throwable failure) {
            String stage = test == null ? "init" : test.stage;
            if (failure instanceof java.net.NoRouteToHostException) stage = "route";
            else if (failure instanceof java.net.SocketTimeoutException) stage += "_timeout";
            else if (failure instanceof SocketException) stage += "_socket";
            reply("FAILED " + stage);
            System.exit(1);
        }
    }
}
