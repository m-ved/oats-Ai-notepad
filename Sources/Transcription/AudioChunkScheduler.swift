import AVFoundation
import Foundation
import os

/// Clear boundary for future local voice activity detection (e.g., Silero VAD CoreML/ONNX).
/// Keeping VAD behind a lightweight protocol avoids coupling AudioPipeline or ASR providers to any single VAD runtime.
protocol VoiceActivityDetector: Sendable {
    func detectSpeech(in chunk: AudioChunk) -> Bool
}

struct EnergyVoiceActivityDetector: VoiceActivityDetector {
    let rmsThreshold: Double

    init(rmsThreshold: Double = 0.005) {
        self.rmsThreshold = rmsThreshold
    }

    func detectSpeech(in chunk: AudioChunk) -> Bool {
        !chunk.isSilence && chunk.rmsLevel >= rmsThreshold
    }
}

struct AudioBackpressureMetrics: Equatable, Codable, Sendable {
    let stream: TranscriptionSourceStream
    let enqueuedChunks: Int
    let deliveredChunks: Int
    let droppedChunks: Int
    let bufferedChunks: Int
    let bufferedSeconds: Double
    let lostCoverageSeconds: Double
}

/// Bounded, non-blocking per-stream queue that decouples AudioPipeline from asynchronous transcription.
/// Enqueueing NEVER blocks or performs AI inference; overflow drops the oldest chunk and explicitly
/// records lost transcription coverage and a discontinuity marker.
final class BoundedAudioChunkChannel: @unchecked Sendable {
    private struct State {
        var queue: [AudioChunk] = []
        var waiters: [CheckedContinuation<AudioChunk?, Never>] = []
        var enqueued = 0
        var delivered = 0
        var dropped = 0
        var lostCoverageSeconds = 0.0
        var bufferedSeconds = 0.0
        var pendingDropDiscontinuity: AudioDiscontinuityReference?
        var finished = false
        var decoderFailed = false
    }

    let stream: TranscriptionSourceStream
    let maxBufferedChunks: Int
    private let lock = OSAllocatedUnfairLock(initialState: State())

    init(stream: TranscriptionSourceStream, maxBufferedChunks: Int = 32) {
        self.stream = stream
        self.maxBufferedChunks = max(1, maxBufferedChunks)
    }

    /// Non-blocking enqueue safe to call from the serial audio processing worker.
    @discardableResult
    func enqueue(_ chunk: AudioChunk) -> Bool {
        var receiver: CheckedContinuation<AudioChunk?, Never>?
        let accepted = lock.withLock { state in
            if state.decoderFailed {
                state.enqueued += 1
                state.dropped += 1
                state.lostCoverageSeconds += chunk.durationSeconds
                return false
            }
            guard !state.finished else { return false }
            state.enqueued += 1
            if !state.waiters.isEmpty {
                receiver = state.waiters.removeFirst()
                state.delivered += 1
                return true
            }

            if state.queue.count >= maxBufferedChunks {
                let evicted = state.queue.removeFirst()
                state.bufferedSeconds = max(0, state.bufferedSeconds - evicted.durationSeconds)
                state.dropped += 1
                state.lostCoverageSeconds += evicted.durationSeconds
                let dropRef = AudioDiscontinuityReference(
                    sourceStream: stream,
                    timestampSeconds: evicted.startTimeSeconds,
                    hostTime: evicted.sourceHostTime,
                    reason: "backpressureDrop",
                    missingDurationSeconds: evicted.durationSeconds
                )
                if let existing = state.pendingDropDiscontinuity {
                    state.pendingDropDiscontinuity = AudioDiscontinuityReference(
                        sourceStream: stream,
                        timestampSeconds: existing.timestampSeconds,
                        hostTime: existing.hostTime,
                        reason: "backpressureDrop",
                        missingDurationSeconds: (existing.missingDurationSeconds ?? 0) + evicted.durationSeconds
                    )
                } else {
                    state.pendingDropDiscontinuity = dropRef
                }
            }

            state.queue.append(chunk)
            state.bufferedSeconds += chunk.durationSeconds
            return true
        }
        receiver?.resume(returning: chunk)
        return accepted
    }

    func next() async -> AudioChunk? {
        return await withCheckedContinuation { continuation in
            let immediate: (Bool, AudioChunk?) = lock.withLock { state in
                if !state.queue.isEmpty {
                    var chunk = state.queue.removeFirst()
                    if let gap = state.pendingDropDiscontinuity {
                        chunk.discontinuities.insert(gap, at: 0)
                        state.pendingDropDiscontinuity = nil
                    }
                    state.bufferedSeconds = max(0, state.bufferedSeconds - chunk.durationSeconds)
                    state.delivered += 1
                    return (true, chunk)
                }
                if state.finished {
                    return (true, nil)
                }
                state.waiters.append(continuation)
                return (false, nil)
            }
            if immediate.0 {
                continuation.resume(returning: immediate.1)
            }
        }
    }

    func finish() {
        let waiters: [CheckedContinuation<AudioChunk?, Never>] = lock.withLock { state in
            state.finished = true
            let pending = state.waiters
            state.waiters.removeAll(keepingCapacity: false)
            return pending
        }
        for waiter in waiters {
            waiter.resume(returning: nil)
        }
    }

    func markDecoderFailed(unfinalizedSeconds: Double) {
        lock.withLock { state in
            guard !state.decoderFailed else { return }
            state.decoderFailed = true
            state.dropped += state.queue.count
            state.lostCoverageSeconds += unfinalizedSeconds + state.bufferedSeconds
            state.queue.removeAll()
            state.bufferedSeconds = 0
        }
        finish()
    }

    /// Audio the transcriber will never see. `chunks` is zero for audio not yet cut into chunks.
    func recordLoss(seconds: Double, chunks: Int = 0) {
        lock.withLock { state in
            state.lostCoverageSeconds += seconds
            state.dropped += chunks
        }
    }

    func cancelAndClear() {
        let waiters: [CheckedContinuation<AudioChunk?, Never>] = lock.withLock { state in
            state.finished = true
            state.dropped += state.queue.count
            state.lostCoverageSeconds += state.bufferedSeconds
            state.queue.removeAll(keepingCapacity: false)
            state.bufferedSeconds = 0
            let pending = state.waiters
            state.waiters.removeAll(keepingCapacity: false)
            return pending
        }
        for waiter in waiters {
            waiter.resume(returning: nil)
        }
    }

    func metrics() -> AudioBackpressureMetrics {
        lock.withLock { state in
            AudioBackpressureMetrics(
                stream: stream,
                enqueuedChunks: state.enqueued,
                deliveredChunks: state.delivered,
                droppedChunks: state.dropped,
                bufferedChunks: state.queue.count,
                bufferedSeconds: state.bufferedSeconds,
                lostCoverageSeconds: state.lostCoverageSeconds
            )
        }
    }
}

/// Schedules independent 16 kHz mono PCM16 streams from `AudioPipeline` into fixed-duration
/// `AudioChunk` values with monotonic timestamps, original Core Audio timing preservation,
/// pause/resume boundaries, discontinuity tracking, and bounded backpressure.
///
/// Safe to feed synchronously from `AudioPipeline` on the serial worker: performs NO AI inference
/// and NEVER blocks the audio capture thread or worker.
final class AudioChunkScheduler: @unchecked Sendable {
    private struct StreamAccumulator {
        let stream: TranscriptionSourceStream
        var pcmBytes = Data()
        var frameCount = 0
        var chunkStartHost: UInt64 = 0
        var chunkStartSample: Double?
        var chunkStartSeconds: Double = 0
        var hasChunkStart = false
        var lastEndSeconds: Double = 0
        var nextSequence: UInt64 = 0
        var pendingDiscontinuities: [AudioDiscontinuityReference] = []
        var squareSum = 0.0
    }

    private struct State {
        var sessionAnchorHost: UInt64?
        var accumulators: [TranscriptionSourceStream: StreamAccumulator]
        var paused = false
        var closed = false
        /// Closed by cancel() while capture may continue. Later audio is counted as lost.
        var cancelled = false
    }

    let chunkDurationSeconds: TimeInterval
    let targetFramesPerChunk: Int
    let silenceThresholdRMS: Double
    private let channels: [TranscriptionSourceStream: BoundedAudioChunkChannel]
    private let lock: OSAllocatedUnfairLock<State>

    init(chunkDurationSeconds: TimeInterval = 1.0,
         maxBufferedChunksPerStream: Int = 32,
         silenceThresholdRMS: Double = 1e-4) {
        let clampedDuration = max(0.1, chunkDurationSeconds)
        self.chunkDurationSeconds = clampedDuration
        self.targetFramesPerChunk = max(160, Int((clampedDuration * AudioChunk.expectedSampleRate).rounded()))
        self.silenceThresholdRMS = silenceThresholdRMS
        var chanMap: [TranscriptionSourceStream: BoundedAudioChunkChannel] = [:]
        var accMap: [TranscriptionSourceStream: StreamAccumulator] = [:]
        for stream in TranscriptionSourceStream.allCases {
            chanMap[stream] = BoundedAudioChunkChannel(stream: stream, maxBufferedChunks: maxBufferedChunksPerStream)
            accMap[stream] = StreamAccumulator(stream: stream)
        }
        self.channels = chanMap
        self.lock = OSAllocatedUnfairLock(initialState: State(sessionAnchorHost: nil, accumulators: accMap))
    }

    /// Returns an `AsyncStream` delivering chunks for one independent audio source stream.
    func chunkStream(for stream: TranscriptionSourceStream) -> AsyncStream<AudioChunk> {
        let channel = channels[stream]!
        // Pull directly from the bounded channel. A forwarding Task with an unbounded
        // AsyncStream buffer would hide the real inference backlog.
        return AsyncStream(unfolding: { await channel.next() })
    }

    func anchorIfNeeded(at host: UInt64) {
        lock.withLock { state in
            if state.sessionAnchorHost == nil { state.sessionAnchorHost = host }
        }
    }

    /// Non-blocking ingestion from `AudioPipeline` (16 kHz mono signed Int16 PCM).
    func ingest(microphone: Bool,
                pcm16Buffer: AVAudioPCMBuffer,
                hostTime: UInt64,
                sampleTime: Double?,
                flags: [String]) {
        guard pcm16Buffer.frameLength > 0,
              pcm16Buffer.format.commonFormat == .pcmFormatInt16,
              pcm16Buffer.format.sampleRate == AudioChunk.expectedSampleRate,
              pcm16Buffer.format.channelCount == 1,
              let samples = pcm16Buffer.int16ChannelData?[0] else { return }
        let frameCount = Int(pcm16Buffer.frameLength)
        let data = samples.withMemoryRebound(to: UInt8.self, capacity: frameCount * 2) {
            Data(bytes: $0, count: frameCount * 2)
        }
        ingestPCM16(stream: microphone ? .microphone : .application,
                    pcm16Data: data,
                    frameCount: frameCount,
                    hostTime: hostTime,
                    sampleTime: sampleTime,
                    flags: flags)
    }

    /// Direct PCM16 little-endian ingestion (used by both AudioPipeline and deterministic tests).
    func ingestPCM16(stream: TranscriptionSourceStream,
                     pcm16Data: Data,
                     frameCount: Int,
                     hostTime: UInt64,
                     sampleTime: Double? = nil,
                     flags: [String] = []) {
        guard frameCount > 0, pcm16Data.count >= frameCount * 2 else { return }
        if lock.withLock({ $0.cancelled && !$0.paused }) {
            channels[stream]?.recordLoss(seconds: Double(frameCount) / AudioChunk.expectedSampleRate)
            return
        }
        let emitted: [AudioChunk] = lock.withLock { state in
            guard !state.closed, !state.paused else { return [] }
            if state.sessionAnchorHost == nil, hostTime != 0 {
                state.sessionAnchorHost = hostTime
            }
            var acc = state.accumulators[stream]!
            var ready: [AudioChunk] = []

            let resolvedStart = computeMonotonicStart(
                anchorHost: state.sessionAnchorHost,
                hostTime: hostTime,
                lastEndSeconds: acc.lastEndSeconds
            )

            // Flush accumulated audio before a discontinuity (e.g., formatChange, sequenceGap)
            // so the boundary is accurately preserved and attributed.
            let significantFlags = flags.filter { $0 != "missingHostTime" }
            if !significantFlags.isEmpty {
                if acc.frameCount > 0 {
                    ready.append(finalizeChunk(&acc))
                }
                for reason in significantFlags {
                    acc.pendingDiscontinuities.append(AudioDiscontinuityReference(
                        sourceStream: stream,
                        timestampSeconds: resolvedStart,
                        hostTime: hostTime,
                        reason: reason
                    ))
                }
            }

            let sampleBytes = frameCount * 2
            var offsetFrames = 0
            while offsetFrames < frameCount {
                if !acc.hasChunkStart {
                    let subOffsetSec = Double(offsetFrames) / AudioChunk.expectedSampleRate
                    acc.chunkStartSeconds = max(acc.lastEndSeconds, resolvedStart + subOffsetSec)
                    acc.chunkStartHost = hostTime == 0 ? 0 : hostTime + AVAudioTime.hostTime(forSeconds: subOffsetSec)
                    // Native sample positions refer to the input rate, which can differ from 16 kHz.
                    acc.chunkStartSample = offsetFrames == 0 ? sampleTime : nil
                    acc.hasChunkStart = true
                }
                let needed = targetFramesPerChunk - acc.frameCount
                let take = min(needed, frameCount - offsetFrames)
                let byteStart = offsetFrames * 2
                let byteEnd = min(sampleBytes, byteStart + take * 2)
                let slice = pcm16Data[byteStart..<byteEnd]
                acc.pcmBytes.append(slice)
                acc.squareSum += computeSquareSum(slice)
                acc.frameCount += take
                offsetFrames += take

                if acc.frameCount >= targetFramesPerChunk {
                    ready.append(finalizeChunk(&acc))
                }
            }

            state.accumulators[stream] = acc
            return ready
        }

        let channel = channels[stream]!
        for chunk in emitted {
            channel.enqueue(chunk)
        }
    }

    /// Flushes partial chunks on pause/boundary and records a discontinuity marker for downstream consumers.
    func markBoundary(_ reason: String, hostTime: UInt64 = mach_absolute_time(), pause: Bool = false) {
        let flushed: [(TranscriptionSourceStream, AudioChunk)] = lock.withLock { state in
            if pause, !state.closed || state.cancelled { state.paused = true }
            guard !state.closed else { return [] }
            var results: [(TranscriptionSourceStream, AudioChunk)] = []
            for stream in TranscriptionSourceStream.allCases {
                var acc = state.accumulators[stream]!
                if acc.frameCount > 0 {
                    results.append((stream, finalizeChunk(&acc)))
                }
                let ts = computeMonotonicStart(anchorHost: state.sessionAnchorHost,
                                               hostTime: hostTime,
                                               lastEndSeconds: acc.lastEndSeconds)
                acc.pendingDiscontinuities.append(AudioDiscontinuityReference(
                    sourceStream: stream,
                    timestampSeconds: ts,
                    hostTime: hostTime,
                    reason: "boundary:\(reason)"
                ))
                if pause {
                    // Deliver a control marker even if the last audio chunk was exactly full.
                    acc.chunkStartSeconds = ts
                    acc.chunkStartHost = hostTime
                    acc.chunkStartSample = nil
                    results.append((stream, finalizeChunk(&acc)))
                }
                state.accumulators[stream] = acc
            }
            return results
        }
        for (stream, chunk) in flushed {
            channels[stream]?.enqueue(chunk)
        }
    }

    func resume() {
        lock.withLock { state in
            guard !state.closed || state.cancelled else { return }
            state.paused = false
        }
    }

    /// Flushes all remaining buffered PCM frames into final chunks and closes both stream channels.
    func finish() {
        let flushed: [(TranscriptionSourceStream, AudioChunk)] = lock.withLock { state in
            guard !state.closed else { return [] }
            state.closed = true
            var results: [(TranscriptionSourceStream, AudioChunk)] = []
            for stream in TranscriptionSourceStream.allCases {
                var acc = state.accumulators[stream]!
                if acc.frameCount > 0 {
                    results.append((stream, finalizeChunk(&acc)))
                }
                state.accumulators[stream] = acc
            }
            return results
        }
        for (stream, chunk) in flushed {
            channels[stream]?.enqueue(chunk)
        }
        for channel in channels.values {
            channel.finish()
        }
    }

    /// Immediately cancels and discards buffered chunks without blocking. The discarded audio,
    /// and any still captured afterwards, counts as lost coverage.
    func cancel() {
        let partial: [TranscriptionSourceStream: Int] = lock.withLock { state in
            if !state.closed { state.cancelled = true }
            state.closed = true
            let frames = state.accumulators.mapValues(\.frameCount)
            for stream in TranscriptionSourceStream.allCases {
                state.accumulators[stream]?.pcmBytes.removeAll(keepingCapacity: false)
                state.accumulators[stream]?.frameCount = 0
            }
            return frames
        }
        for (stream, channel) in channels {
            channel.recordLoss(seconds: Double(partial[stream] ?? 0) / AudioChunk.expectedSampleRate)
            channel.cancelAndClear()
        }
    }

    func markDecoderFailed(for stream: TranscriptionSourceStream, unfinalizedSeconds: Double) {
        channels[stream]?.markDecoderFailed(unfinalizedSeconds: unfinalizedSeconds)
    }

    func recordLoss(for stream: TranscriptionSourceStream, seconds: Double, chunks: Int = 0) {
        channels[stream]?.recordLoss(seconds: seconds, chunks: chunks)
    }

    func backpressureMetrics(for stream: TranscriptionSourceStream) -> AudioBackpressureMetrics {
        channels[stream]!.metrics()
    }

    func allBackpressureMetrics() -> [TranscriptionSourceStream: AudioBackpressureMetrics] {
        var out: [TranscriptionSourceStream: AudioBackpressureMetrics] = [:]
        for (stream, channel) in channels {
            out[stream] = channel.metrics()
        }
        return out
    }

    private func computeMonotonicStart(anchorHost: UInt64?, hostTime: UInt64, lastEndSeconds: Double) -> Double {
        guard let anchorHost, hostTime != 0 else { return lastEndSeconds }
        let delta: Double
        if hostTime >= anchorHost {
            delta = AVAudioTime.seconds(forHostTime: hostTime - anchorHost)
        } else {
            // If an earlier-started stream had a lower host timestamp, clamp monotonically.
            delta = 0
        }
        return max(lastEndSeconds, delta)
    }

    private func computeSquareSum(_ pcmSlice: Data) -> Double {
        let count = pcmSlice.count / 2
        guard count > 0 else { return 0 }
        return pcmSlice.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: Int16.self)
            var sum = 0.0
            let scale = 1.0 / 32_768.0
            for i in 0..<count {
                let v = Double(Int16(littleEndian: ptr[i])) * scale
                sum += v * v
            }
            return sum
        }
    }

    private func finalizeChunk(_ acc: inout StreamAccumulator) -> AudioChunk {
        let frames = acc.frameCount
        let duration = Double(frames) / AudioChunk.expectedSampleRate
        let rms = frames > 0 ? sqrt(acc.squareSum / Double(frames)) : 0.0
        let chunk = AudioChunk(
            sequence: acc.nextSequence,
            sourceStream: acc.stream,
            sampleRate: AudioChunk.expectedSampleRate,
            channelCount: AudioChunk.expectedChannels,
            pcm16Data: acc.pcmBytes,
            frameCount: frames,
            startTimeSeconds: acc.chunkStartSeconds,
            durationSeconds: duration,
            sourceHostTime: acc.chunkStartHost,
            sourceSampleTime: acc.chunkStartSample,
            discontinuities: acc.pendingDiscontinuities,
            rmsLevel: rms,
            isSilence: rms < silenceThresholdRMS
        )
        acc.nextSequence += 1
        acc.lastEndSeconds = chunk.endTimeSeconds
        acc.pcmBytes = Data()
        acc.frameCount = 0
        acc.squareSum = 0
        acc.hasChunkStart = false
        acc.pendingDiscontinuities = []
        return chunk
    }
}
