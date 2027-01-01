import AVFAudio
import CoreAudio
import Foundation

// Offline synthetic PCM. No device, audio session, tap creation or playback.
@main
struct ProcessTapTests {
    static func buffer(_ format: AVAudioFormat, _ frames: Int, _ scale: Float = 0.25) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(frames))!
        b.frameLength = UInt32(frames)
        for ch in 0..<Int(format.channelCount) {
            let value = ch == 0 ? scale : -scale
            for i in 0..<frames {
                if let p = b.floatChannelData { p[ch][i * b.stride] = value }
                else { b.int16ChannelData![ch][i * b.stride] = Int16(value * 32768) }
            }
        }
        return b
    }

    static func verifyPacket(_ packet: Data, mono: Bool, amplitude: Int = 8192) {
        precondition(packet.count == 1920)
        for offset in [440, 1320, 1600] {
            let l = Int(Int16(bitPattern: UInt16(packet[offset]) | UInt16(packet[offset + 1]) << 8))
            let r = Int(Int16(bitPattern: UInt16(packet[offset + 2]) | UInt16(packet[offset + 3]) << 8))
            precondition(abs(l - amplitude) <= 8 && abs(r - (mono ? amplitude : -amplitude)) <= 8,
                         "sample mismatch: \(l) / \(r)")
        }
    }

    static func main() throws {
        let silence = Data(repeating: 0, count: 1920), signal = Data(repeating: 2, count: 1920)
        var admission = TapAdmission(), switches = 0
        precondition(!admission.confirmReceiver() && !admission.preflight(silence))
        precondition(!admission.confirmReceiver() && !admission.preflight(Data([2])))
        do { _ = try admission.output(signal) { switches += 1; return true }
            preconditionFailure("switch before preflight") } catch {}
        precondition(admission.preflight(signal))
        do { _ = try admission.output(signal) { switches += 1; return true }
            preconditionFailure("switch before receiver ACK") } catch {}
        precondition(switches == 0 && admission.confirmReceiver() && !admission.confirmReceiver())
        for _ in 0..<150 {
            let next = try admission.output(silence) { switches += 1; return true }
            precondition(next == silence && switches == 0)
        }
        do { _ = try admission.output(silence) { true }; preconditionFailure("missing silence timeout") }
        catch TapInterruption.silence {}
        admission = TapAdmission()
        precondition(admission.preflight(signal) && admission.confirmReceiver())
        do { _ = try admission.output(signal) { false }; preconditionFailure("unverified route accepted") }
        catch TapInterruption.switchFailed {}
        let probe = try admission.output(signal) { switches += 1; return true }
        let live = try admission.output(signal) { switches += 1; return true }
        precondition(probe == silence && live == signal && switches == 1)
        for _ in 0..<299 { _ = try admission.output(silence) { false } }
        _ = try admission.output(signal) { false }
        for _ in 0..<299 { _ = try admission.output(silence) { false } }
        do { _ = try admission.output(silence) { false }; preconditionFailure("stuck mute") }
        catch TapInterruption.silence {}
        print("PASS sustained digital silence releases the route, short pauses resume")
        for cycle in 1...20 {
            var next = TapAdmission()
            precondition(!next.confirmReceiver() && !next.preflight(silence))
            precondition(next.preflight(signal) && next.confirmReceiver())
            let first = try next.output(signal) { switches += 1; return true }
            let real = try next.output(signal) { switches += 1; return true }
            precondition(first == silence && real == signal && switches == cycle + 1)
        }
        print("PASS preflight, ACK guard, route failure, no probe echo and 20 restarts (simulated)")
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000,
                                   channels: 2, interleaved: true)!
        let shape=format.streamDescription.pointee
        precondition(TapPackets.sameFormat(shape,shape))
        var other=shape
        other.mSampleRate=44100
        precondition(!TapPackets.sameFormat(shape,other))
        other=shape;other.mFormatFlags ^= kAudioFormatFlagIsNonInterleaved
        precondition(!TapPackets.sameFormat(shape,other))
        let q = try TapPackets(format: shape)
        var empty=AudioBufferList(mNumberBuffers:0,mBuffers:AudioBuffer())
        q.push(&empty)
        let gap=try q.take()
        precondition(gap==nil && q.discardProbe())
        let changed=try TapPackets(format:shape)
        changed.invalidate()
        do { _=try changed.take();preconditionFailure("lost format change") }catch{}
        print("PASS unchanged HAL format, empty restart callback, rate or plane change and invalidation")
        let a = buffer(format, 119), b = buffer(format, 361)
        q.push(a.audioBufferList)
        let short = try q.take()
        precondition(short == nil)
        q.push(b.audioBufferList)
        let whole = try q.take()
        verifyPacket(whole!, mono: false)

        // Overflow keeps at most the newest 50 ms, never stale data.
        let old = buffer(format, 480, 0.125), recent = buffer(format, 2400)
        q.push(old.audioBufferList)
        q.push(recent.audioBufferList)
        var packets = 0
        while let bytes = try q.take() {
            verifyPacket(bytes, mono: false)
            packets += 1
        }
        precondition(packets == 5)
        print("PASS fragmented buffers, ring wrap, 50 ms cap and exact little-endian packets")
        q.push(a.audioBufferList)
        _ = try q.take()
        q.push(old.audioBufferList)
        precondition(q.discardProbe())
        q.push(recent.audioBufferList)
        let first = try q.take()
        verifyPacket(first!, mono: false)

        var formats = 0
        for rate in [32000.0, 44100, 48000, 96000, 192000] {
            for kind in [AVAudioCommonFormat.pcmFormatFloat32, .pcmFormatInt16] {
                for channels: UInt32 in [1, 2] {
                    for interleaved in [true, false] {
                        let f = AVAudioFormat(commonFormat: kind, sampleRate: rate,
                                              channels: channels, interleaved: interleaved)!
                        let queue = try TapPackets(format: f.streamDescription.pointee)
                        let quiet = buffer(f, Int(rate / 50), 0)
                        queue.push(quiet.audioBufferList)
                        let silentPacket = try queue.take()
                        precondition(silentPacket == silence, "digital silence acquired noise")
                        precondition(queue.discardProbe())
                        let samples = buffer(f, Int(rate / 100))
                        var count = 0
                        for _ in 0..<100 {
                            queue.push(samples.audioBufferList)
                            while let bytes = try queue.take() {
                                verifyPacket(bytes, mono: channels == 1)
                                count += 1
                            }
                        }
                        precondition((99...100).contains(count), "sample drift \(f), got \(count) packets")
                        formats += 1
                    }
                }
            }
        }
        print("PASS \(formats) PCM conversions: 32/44.1/48/96/192 kHz, mono/stereo, packed/planar, Float32/Int16")
        var wrong = format.streamDescription.pointee
        wrong.mChannelsPerFrame = 6
        precondition((try? TapPackets(format: wrong)) == nil)
        wrong = format.streamDescription.pointee
        wrong.mSampleRate = .nan
        precondition((try? TapPackets(format: wrong)) == nil)
        var invalid = AudioBufferList(mNumberBuffers: 1,
                                      mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 7, mData: nil))
        q.push(&invalid)
        do { _ = try q.take(); preconditionFailure("accepted malformed packet") }
        catch { print("PASS invalid formats and malformed block rejection") }
    }
}
