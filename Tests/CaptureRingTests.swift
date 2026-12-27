import AVFoundation
import CaptureRing
import XCTest

final class CaptureRingTests: XCTestCase {
    private func buffer(channels: AVAudioChannelCount = 1, frames: UInt32 = 8) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: channels))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        return buffer
    }

    func testBoundedDropAndSequenceGapAtWraparound() throws {
        let ring = try XCTUnwrap(ring_create(1, 4, 1))
        defer { ring_destroy(ring) }
        let input = try buffer(), output = try buffer()
        let capacity = Int(ring_slot_count)
        var stamp = AudioTimeStamp()
        stamp.mFlags = [.sampleTimeValid, .hostTimeValid]
        func write(_ index: Int) {
            stamp.mHostTime = UInt64(100 + index)
            stamp.mSampleTime = Double(index * 8)
            input.floatChannelData![0][0] = Float(index)
            ring_write(ring, input.audioBufferList, input.frameLength, &stamp, mach_absolute_time())
        }
        for index in 0...capacity { write(index) }
        XCTAssertEqual(ring_occupancy(ring), 1)
        XCTAssertEqual(ring_drops(ring), 8)
        var packet = RingPacket()
        for index in 0..<capacity {
            XCTAssertTrue(ring_read(ring, output.mutableAudioBufferList, &packet))
            XCTAssertEqual(packet.sequence, UInt64(index))
            XCTAssertEqual(packet.frames, 8)
            XCTAssertEqual(packet.time.mHostTime, UInt64(100 + index))
            XCTAssertEqual(packet.time.mSampleTime, Double(index * 8))
            XCTAssertEqual(packet.time.mFlags, stamp.mFlags)
            XCTAssertEqual(output.floatChannelData![0][0], Float(index))
        }
        XCTAssertFalse(ring_read(ring, output.mutableAudioBufferList, &packet))
        write(capacity + 1)
        XCTAssertTrue(ring_read(ring, output.mutableAudioBufferList, &packet))
        XCTAssertEqual(packet.sequence, UInt64(capacity + 1))
        XCTAssertEqual(ring_occupancy(ring), 0)
        XCTAssertFalse(ring_invalid_layout(ring))
    }

    func testSmallDestinationLeavesPacketAvailableForRetry() throws {
        let ring = try XCTUnwrap(ring_create(1, 4, 1))
        defer { ring_destroy(ring) }
        let input = try buffer(), small = try buffer(frames: 2), full = try buffer()
        var stamp = AudioTimeStamp(), packet = RingPacket()
        ring_write(ring, input.audioBufferList, input.frameLength, &stamp, mach_absolute_time())
        XCTAssertFalse(ring_read(ring, small.mutableAudioBufferList, &packet))
        XCTAssertTrue(ring_read(ring, full.mutableAudioBufferList, &packet))
        XCTAssertEqual(packet.frames, input.frameLength)
        XCTAssertEqual(ring_drops(ring), 0)
    }

    func testPlanarChannelsCopiedIndependently() throws {
        let ring = try XCTUnwrap(ring_create(2, 4, 1))
        defer { ring_destroy(ring) }
        let input = try buffer(channels: 2), output = try buffer(channels: 2)
        input.floatChannelData![0][3] = 0.75
        input.floatChannelData![1][3] = -0.125
        var stamp = AudioTimeStamp(), packet = RingPacket()
        ring_write(ring, input.audioBufferList, 8, &stamp, mach_absolute_time())
        input.floatChannelData![0][3] = 0
        XCTAssertTrue(ring_read(ring, output.mutableAudioBufferList, &packet))
        XCTAssertEqual(output.floatChannelData![0][3], 0.75)
        XCTAssertEqual(output.floatChannelData![1][3], -0.125)
    }

    func testInvalidLayoutAndOversizePacketsFailClosed() throws {
        XCTAssertNil(ring_create(0, 4, 1))
        XCTAssertNil(ring_create(32, 128, 1))
        let input = try buffer(), stereo = try XCTUnwrap(ring_create(2, 4, 1))
        defer { ring_destroy(stereo) }
        var stamp = AudioTimeStamp()
        ring_write(stereo, input.audioBufferList, 8, &stamp, mach_absolute_time())
        XCTAssertTrue(ring_invalid_layout(stereo))
        XCTAssertEqual(ring_drops(stereo), 8)
        XCTAssertEqual(ring_occupancy(stereo), 0)

        let mono = try XCTUnwrap(ring_create(1, 4, 1))
        defer { ring_destroy(mono) }
        let oversized = try buffer(frames: UInt32(ring_frame_capacity) + 1)
        ring_write(mono, oversized.audioBufferList, oversized.frameLength, &stamp, mach_absolute_time())
        XCTAssertEqual(ring_drops(mono), UInt64(oversized.frameLength))
        XCTAssertEqual(ring_occupancy(mono), 0)
    }

    func testFrameCapacityWraparoundAndOverflowPreservesDropsAndIntegrity() throws {
        // 2 planar Float32 channels, 16 packet slots, 20 total frames capacity.
        let ring = try XCTUnwrap(ring_create_with_capacity(2, 4, 1, 16, 20))
        defer { ring_destroy(ring) }
        let pkt = try buffer(channels: 2, frames: 8)
        let out = try buffer(channels: 2, frames: 16)
        var stamp = AudioTimeStamp()
        stamp.mFlags = [.hostTimeValid, .sampleTimeValid]

        func fill(_ tag: Float) {
            for f in 0..<8 {
                pkt.floatChannelData![0][f] = tag + Float(f) * 0.01
                pkt.floatChannelData![1][f] = -tag - Float(f) * 0.01
            }
        }

        // Write 2 packets (16 frames <= 20). Third packet (24 > 20) must drop on frame capacity.
        fill(1); stamp.mHostTime = 10; stamp.mSampleTime = 0
        ring_write(ring, pkt.audioBufferList, 8, &stamp, mach_absolute_time())
        fill(2); stamp.mHostTime = 20; stamp.mSampleTime = 8
        ring_write(ring, pkt.audioBufferList, 8, &stamp, mach_absolute_time())
        fill(3); stamp.mHostTime = 30; stamp.mSampleTime = 16
        ring_write(ring, pkt.audioBufferList, 8, &stamp, mach_absolute_time())
        XCTAssertEqual(ring_drops(ring), 8)
        XCTAssertEqual(ring_occupancy(ring), 16.0 / 20.0, accuracy: 1e-6)

        // Read packet 0 (frees 8 frames -> frameOffset advances to 8), then write packet 3
        // which wraps across the end of the 20-frame buffer (indices 16..19 and 0..3).
        var rp = RingPacket()
        XCTAssertTrue(ring_read(ring, out.mutableAudioBufferList, &rp))
        XCTAssertEqual(rp.sequence, 0)
        XCTAssertEqual(out.floatChannelData![0][0], 1.0, accuracy: 1e-5)
        XCTAssertEqual(out.floatChannelData![1][7], -1.07, accuracy: 1e-5)

        fill(4); stamp.mHostTime = 40; stamp.mSampleTime = 24
        ring_write(ring, pkt.audioBufferList, 8, &stamp, mach_absolute_time())
        XCTAssertEqual(ring_drops(ring), 8)

        // Read packet 1 and wrapped packet 3 (sequence 3).
        XCTAssertTrue(ring_read(ring, out.mutableAudioBufferList, &rp))
        XCTAssertEqual(rp.sequence, 1)
        XCTAssertEqual(out.floatChannelData![0][0], 2.0, accuracy: 1e-5)

        XCTAssertTrue(ring_read(ring, out.mutableAudioBufferList, &rp))
        XCTAssertEqual(rp.sequence, 3)
        for f in 0..<8 {
            XCTAssertEqual(out.floatChannelData![0][f], 4.0 + Float(f) * 0.01, accuracy: 1e-5)
            XCTAssertEqual(out.floatChannelData![1][f], -4.0 - Float(f) * 0.01, accuracy: 1e-5)
        }
        XCTAssertFalse(ring_read(ring, out.mutableAudioBufferList, &rp))
        XCTAssertEqual(ring_occupancy(ring), 0)
    }

    func testStartupBurstDelaysUpToThreeSecondsAt48kHzProduceZeroDrops() throws {
        // Matches StreamQueue sizing at 48 kHz stereo interleaved (5.0 s = 240,000 frames).
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                                 channels: 2, interleaved: true))
        let pkt = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        pkt.frameLength = 512
        let dest = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(ring_frame_capacity)))
        for delayMS in [100, 500, 1600, 2000, 3000] {
            let ring = try XCTUnwrap(ring_create_with_capacity(1, 8, 2, UInt32(ring_slot_count), 240_000))
            defer { ring_destroy(ring) }
            let count = Int(round(Double(delayMS) / 1000.0 * 48_000.0 / 512.0))
            var stamp = AudioTimeStamp()
            stamp.mFlags = [.hostTimeValid, .sampleTimeValid]
            for i in 0..<count {
                stamp.mHostTime = AVAudioTime.hostTime(forSeconds: 1.0 + Double(i) * 512.0 / 48_000.0)
                stamp.mSampleTime = Double(i * 512)
                pkt.floatChannelData![0][0] = Float(i)
                ring_write(ring, pkt.audioBufferList, 512, &stamp, mach_absolute_time())
            }
            XCTAssertEqual(ring_drops(ring), 0, "Expected zero drops for \(delayMS) ms startup delay")
            var rp = RingPacket()
            for i in 0..<count {
                dest.frameLength = dest.frameCapacity
                XCTAssertTrue(ring_read(ring, dest.mutableAudioBufferList, &rp))
                XCTAssertEqual(rp.sequence, UInt64(i))
                XCTAssertEqual(rp.frames, 512)
                XCTAssertEqual(dest.floatChannelData![0][0], Float(i))
            }
            XCTAssertFalse(ring_read(ring, dest.mutableAudioBufferList, &rp))
        }
    }

    func testZeroFrameValidCallbackDoesNotCreateSequenceGap() throws {
        let ring = try XCTUnwrap(ring_create(1, 4, 1))
        defer { ring_destroy(ring) }
        let input = try buffer(), output = try buffer()
        var stamp = AudioTimeStamp()
        stamp.mFlags = [.hostTimeValid]
        stamp.mHostTime = 100
        ring_write(ring, input.audioBufferList, 8, &stamp, mach_absolute_time())
        stamp.mHostTime = 110
        ring_write(ring, input.audioBufferList, 0, &stamp, mach_absolute_time())
        stamp.mHostTime = 120
        ring_write(ring, input.audioBufferList, 8, &stamp, mach_absolute_time())
        var rp = RingPacket()
        XCTAssertTrue(ring_read(ring, output.mutableAudioBufferList, &rp))
        XCTAssertEqual(rp.sequence, 0)
        XCTAssertTrue(ring_read(ring, output.mutableAudioBufferList, &rp))
        XCTAssertEqual(rp.sequence, 1)
        XCTAssertEqual(ring_drops(ring), 0)
        XCTAssertFalse(ring_invalid_layout(ring))
    }

    func testRingNextSequenceAndAUHALBridgeValidation() throws {
        let ring = try XCTUnwrap(ring_create(1, 4, 1))
        defer { ring_destroy(ring) }
        XCTAssertEqual(ring_next_sequence(ring), 0)
        let input = try buffer(), output = try buffer()
        var stamp = AudioTimeStamp()
        stamp.mFlags = [.hostTimeValid]
        stamp.mHostTime = 100
        ring_write(ring, input.audioBufferList, 8, &stamp, mach_absolute_time())
        ring_write(ring, input.audioBufferList, 8, &stamp, mach_absolute_time())
        ring_reject(ring, 8)
        XCTAssertEqual(ring_next_sequence(ring), 3)
        var rp = RingPacket()
        XCTAssertTrue(ring_read(ring, output.mutableAudioBufferList, &rp))
        XCTAssertEqual(rp.sequence, 0)
        XCTAssertTrue(ring_read(ring, output.mutableAudioBufferList, &rp))
        XCTAssertEqual(rp.sequence, 1)
        XCTAssertFalse(ring_read(ring, output.mutableAudioBufferList, &rp))

        // Validate AUHALInputBridge creation/teardown using an offline GenericOutput AudioUnit
        // (never touches physical audio hardware).
        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_GenericOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        let component = try XCTUnwrap(AudioComponentFindNext(nil, &desc))
        var maybeUnit: AudioUnit?
        XCTAssertEqual(AudioComponentInstanceNew(component, &maybeUnit), noErr)
        let unit = try XCTUnwrap(maybeUnit)
        defer { AudioComponentInstanceDispose(unit) }

        XCTAssertNil(auhal_bridge_create(nil, ring, 1, 4, 1, 512))
        XCTAssertNil(auhal_bridge_create(unit, nil, 1, 4, 1, 512))
        XCTAssertNil(auhal_bridge_create(unit, ring, 0, 4, 1, 512))
        XCTAssertNil(auhal_bridge_create(unit, ring, 33, 4, 1, 512))
        XCTAssertNil(auhal_bridge_create(unit, ring, 1, 4, 1, UInt32(ring_frame_capacity) + 1))

        let bridge = try XCTUnwrap(auhal_bridge_create(unit, ring, 1, 4, 1, UInt32(ring_frame_capacity)))
        defer { auhal_bridge_destroy(bridge) }
        XCTAssertEqual(auhal_bridge_last_error(bridge), noErr)
        XCTAssertEqual(auhal_bridge_error_count(bridge), 0)
        XCTAssertEqual(auhal_bridge_callback_count(bridge), 0)
    }
}
