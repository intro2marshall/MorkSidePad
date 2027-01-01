package local.padside.touch;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.concurrent.TimeUnit;

/** Only Pattern.swift's 64-frame, 1920 × 1200 AVC test card is accepted. */
final class VideoCard {
    private static final int WIDTH = 1920, HEIGHT = 1200;
    private final byte[] config;
    private final byte[][] frames = new byte[64][];
    private static void require(boolean value) throws IOException {
        if (!value) throw new IOException();
    }
    private static byte[] body(DataInputStream input, int maximum) throws IOException {
        int size = input.readInt();
        require(size >= 0 && size <= maximum);
        byte[] bytes = new byte[size];
        input.readFully(bytes);
        return bytes;
    }
    private static void send(DataOutputStream output, int tag, byte[] bytes) throws IOException {
        output.writeByte(tag);
        output.writeInt(bytes.length);
        output.write(bytes);
        output.flush();
    }

    VideoCard(String filename) throws IOException {
        File file = new File(filename);
        require(file.isFile() && file.length() > 0 && file.length() <= 2_000_000);
        try (DataInputStream input = new DataInputStream(new FileInputStream(file))) {
            require(input.readUnsignedByte() == 0x81);
            config = body(input, 65536);
            ByteBuffer info = ByteBuffer.wrap(config);
            require(config.length > 9 && info.get() == 1 && info.getShort() == WIDTH &&
                    info.getShort() == HEIGHT && info.getInt() == 1);
            long last = -1;
            for (int i = 0; i < frames.length; i++) {
                require(input.readUnsignedByte() == 0x82);
                frames[i] = body(input, 1024 * 1024);
                ByteBuffer frame = ByteBuffer.wrap(frames[i]);
                require(frames[i].length > 13 && frame.get() == (i == 0 ? 1 : 0));
                long pts = frame.getLong();
                require(pts > last && frame.getInt() == 1);
                last = pts;
            }
            require(input.read() == -1);
        }
    }
    int hello(DataInputStream input) throws IOException {
        require(input.readUnsignedByte() == 1 && input.readInt() == 10 && input.readUnsignedShort() == 2);
        require(input.readUnsignedShort() == WIDTH && input.readUnsignedShort() == HEIGHT);
        int dpi = input.readUnsignedShort(), rate = input.readUnsignedByte(), codecs = input.readUnsignedByte();
        require(dpi >= 70 && dpi <= 1000 && rate >= 30 && rate <= 60);
        require(codecs == 0x81 || codecs == 0x83);
        return rate;
    }
    private static final class Evidence {
        boolean first;
        int elapsed, rendered;
        void accept(DataInputStream input, DataOutputStream output) throws IOException {
            int kind = input.readUnsignedByte();
            byte[] data = body(input, 10);
            if (kind == 5 && data.length == 8) {
                send(output, 0x85, data);
            } else if (kind == 6 && data.length == 0 && !first) {
                // The receiver sends this once, after MediaCodec's render callback.
                first = true;
            } else if (kind == 0x0B && data.length == 10 && first) {
                ByteBuffer sample = ByteBuffer.wrap(data);
                elapsed = sample.getShort() & 65535;
                rendered = sample.getShort() & 65535;
                sample.getShort(); // Dropped frames are not part of this compatibility assertion.
                require(elapsed >= 1000 && elapsed <= 5000 && rendered > 0);
                require(sample.getShort() == 0 && sample.getShort() == 0);
            } else {
                // In particular a packet delivery credit is not a rendered frame.
                throw new IOException();
            }
        }
    }
    String play(int rate, DataInputStream input, DataOutputStream output) throws Exception {
        Evidence evidence = new Evidence();
        send(output, 0x81, config);
        long next = System.nanoTime();
        for (int i = 0; i < 3 * rate + 12; i++) {
            long wait = next - System.nanoTime();
            if (wait > 0) TimeUnit.NANOSECONDS.sleep(wait);
            byte[] frame = frames[i % frames.length];
            ByteBuffer.wrap(frame).putLong(1, System.nanoTime() / 1000);
            send(output, 0x82, frame);
            if (i == 15) {
                long until = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
                while (!evidence.first) {
                    require(System.nanoTime() < until);
                    evidence.accept(input, output);
                }
            }
            next = Math.max(next + 1_000_000_000L / rate, System.nanoTime());
        }
        long until = System.nanoTime() + TimeUnit.SECONDS.toNanos(4);
        while (evidence.rendered == 0) {
            require(System.nanoTime() < until);
            evidence.accept(input, output);
        }
        send(output, 0x86, new byte[0]);
        return "RENDERED " + rate + " " + evidence.elapsed + " " + evidence.rendered;
    }

    void check() throws IOException {
        byte[] greeting = ByteBuffer.allocate(15).put((byte)1).putInt(10).putShort((short)2)
            .putShort((short)WIDTH).putShort((short)HEIGHT).putShort((short)240)
            .put((byte)60).put((byte)0x81).array();
        require(hello(new DataInputStream(new ByteArrayInputStream(greeting))) == 60);
        greeting[14] = 1; // USB HELLO is invalid for this test.
        try { hello(new DataInputStream(new ByteArrayInputStream(greeting))); throw new AssertionError(); }
        catch (IOException expected) {}
        Evidence evidence = new Evidence();
        DataOutputStream out = new DataOutputStream(new ByteArrayOutputStream());
        byte[] delivery = new byte[]{14, 0,0,0,4, 0,0,0,1};
        try {
            evidence.accept(new DataInputStream(new ByteArrayInputStream(delivery)), out);
            throw new AssertionError();
        } catch (IOException expected) { require(!evidence.first); }
    }
}
