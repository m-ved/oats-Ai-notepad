import AVFoundation
import Foundation

protocol CaptureSource: AnyObject {
    var diagnostic: ((CaptureDiagnosticEvent) -> Void)? { get set }
    func start(input: UInt32, process: AppChoice) throws
    func stop()
    func drain(_ consume: (Bool, AVAudioPCMBuffer, UInt64, Double?, UInt64) throws -> Void) throws
    func stats(microphone: Bool) -> (dropped: UInt64, occupancy: Double, maxCallbackMS: Double)
}
extension CaptureSource {
    var diagnostic: ((CaptureDiagnosticEvent) -> Void)? {
        get { nil }
        set {}
    }
}
extension HardwareCapture: CaptureSource {}

struct CaptureSnapshot {
    var mic: StreamReading
    var system: StreamReading
    var drift: Double?
    var startupOffsetMS: Double?
    var elapsed: Double
    var dropped: UInt64
    var occupancy: Double
    var warning: String
}

// All calls, including timer events, are confined to one serial worker queue.
final class RecordingWorker: @unchecked Sendable {
    var update: ((CaptureSnapshot) -> Void)?
    var failure: ((Error) -> Void)?
    /// Optional bounded transcription chunk scheduler attached to receive 16 kHz mono PCM16 frames
    /// without blocking capture or interrupting recording if transcription fails.
    var chunkScheduler: AudioChunkScheduler?
    private var transcriptionPaused = false

    func setTranscriptionPaused(_ paused: Bool) {
        guard running, paused != transcriptionPaused, let chunkScheduler else { return }
        transcriptionPaused = paused
        if paused { chunkScheduler.markBoundary("Transcription paused by user", pause: true) }
        else { chunkScheduler.resume() }
    }
    private let hardware: CaptureSource
    private let queue: DispatchQueue
    private var timer: DispatchSourceTimer?
    private var pipeline: AudioPipeline?
    private var running = false
    private var recoveryError: Error?
    private var folded = true
    private var began = 0.0
    private var accumulated = 0.0
    private var lastOccupancy = 0.0
    private var peakOccupancy = 0.0
    private var previousMicDrops: UInt64 = 0
    private var previousSystemDrops: UInt64 = 0
    private var peakMicCallbackMS = 0.0
    private var peakSystemCallbackMS = 0.0
    private var peakAbsDriftMS: Double?
    var displayInterval = 0.125
    private var lastUpdate = 0.0
    private var micAt = 0.0, appAt = 0.0, audibleAt = 0.0
    private(set) var lastDirectory: URL?
    private(set) var lastSummary: SessionSummary?
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(queue: DispatchQueue, hardware: CaptureSource = HardwareCapture()) {
        self.queue = queue
        self.hardware = hardware
    }

    func prepare(save: Bool, input: String, application: String) throws {
        precondition(pipeline == nil)
        transcriptionPaused = false
        recoveryError = nil
        lastDirectory = nil
        lastSummary = nil
        accumulated = 0
        previousMicDrops = 0
        previousSystemDrops = 0
        peakMicCallbackMS = 0
        peakSystemCallbackMS = 0
        peakOccupancy = 0
        peakAbsDriftMS = nil
        lastOccupancy = 0
        folded = true
        let newPipeline = try AudioPipeline(save: save, input: input, application: application)
        if let scheduler = chunkScheduler {
            newPipeline.audioConsumer = { mic, pcm16, host, sample, flags in
                scheduler.ingest(microphone: mic, pcm16Buffer: pcm16, hostTime: host,
                                 sampleTime: sample, flags: flags)
            }
            newPipeline.boundaryConsumer = { reason, host in
                scheduler.markBoundary(reason, hostTime: host, pause: true)
            }
        }
        pipeline = newPipeline
        lastDirectory = newPipeline.directory
        hardware.diagnostic = { [weak self] event in
            try? self?.pipeline?.recordDiagnostic(event)
        }
    }

    func activate(input: UInt32, process: AppChoice) throws {
        guard !running, pipeline != nil else { return }
        if let recoveryError { throw recoveryError }
        chunkScheduler?.anchorIfNeeded(at: mach_absolute_time())
        if !transcriptionPaused { chunkScheduler?.resume() }
        try hardware.start(input: input, process: process)
        began = now
        micAt = began
        appAt = began
        audibleAt = began
        lastUpdate = 0
        running = true
        folded = false
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // 25 ms cadence (~40 Hz) keeps latency far below the 125 ms display interval while
        // cutting timer wakeups in half with 5 seconds of ring capacity.
        timer.schedule(deadline: .now(), repeating: .milliseconds(25), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            guard let self, self.running else { return }
            do {
                try self.drain()
                if self.now - self.lastUpdate >= self.displayInterval {
                    self.lastUpdate = self.now
                    self.publish()
                }
                if self.now - min(self.micAt, self.appAt) > 8 {
                    throw NSError(domain: "MeetingEngine", code: 2, userInfo: [NSLocalizedDescriptionKey:
                        "Capture callbacks stopped on the \(self.micAt < self.appAt ? "microphone" : "application") stream. Check the device, application and recording permissions."])
                }
            } catch {
                // Quiesce producers on their owning queue before notifying the UI.
                let cause = error
                do { try self.suspend(cause.localizedDescription) }
                catch {
                    self.failure?(CaptureError("\(cause.localizedDescription) Cleanup: \(error.localizedDescription)"))
                    return
                }
                self.failure?(cause)
            }
        }
        self.timer = timer
        timer.resume()
    }

    private func drain() throws {
        guard let pipeline else { return }
        let micStats = hardware.stats(microphone: true)
        let appStats = hardware.stats(microphone: false)
        let currentOcc = max(micStats.occupancy, appStats.occupancy)
        lastOccupancy = max(lastOccupancy, currentOcc)
        peakOccupancy = max(peakOccupancy, currentOcc)
        peakMicCallbackMS = max(peakMicCallbackMS, micStats.maxCallbackMS)
        peakSystemCallbackMS = max(peakSystemCallbackMS, appStats.maxCallbackMS)
        try hardware.drain { mic, buffer, host, sample, seq in
            try pipeline.consume(microphone: mic, buffer: buffer, host: host, sampleTime: sample, sequence: seq)
            if mic { micAt = now } else {
                appAt = now
                if pipeline.system.peak > 0 { audibleAt = appAt }
            }
            if let d = pipeline.driftMS, d.isFinite {
                peakAbsDriftMS = max(peakAbsDriftMS ?? 0, abs(d))
            }
        }
    }

    private func annotatedReadings(for pipeline: AudioPipeline) -> (mic: StreamReading, system: StreamReading, totalDropped: UInt64) {
        let micStats = folded ? (dropped: UInt64(0), occupancy: 0.0, maxCallbackMS: 0.0) : hardware.stats(microphone: true)
        let appStats = folded ? (dropped: UInt64(0), occupancy: 0.0, maxCallbackMS: 0.0) : hardware.stats(microphone: false)
        var micReading = pipeline.mic
        micReading.droppedFrames = previousMicDrops + micStats.dropped
        micReading.occupancy = micStats.occupancy
        micReading.maxCallbackMS = max(peakMicCallbackMS, micStats.maxCallbackMS)
        var appReading = pipeline.system
        appReading.droppedFrames = previousSystemDrops + appStats.dropped
        appReading.occupancy = appStats.occupancy
        appReading.maxCallbackMS = max(peakSystemCallbackMS, appStats.maxCallbackMS)
        return (micReading, appReading, micReading.droppedFrames + appReading.droppedFrames)
    }

    private func publish() {
        guard let pipeline else { return }
        let (micReading, appReading, totalDropped) = annotatedReadings(for: pipeline)
        update?(CaptureSnapshot(mic: micReading, system: appReading, drift: pipeline.driftMS,
                                startupOffsetMS: pipeline.startupOffsetMS,
                                elapsed: accumulated + (running ? now - began : 0),
                                dropped: totalDropped,
                                occupancy: lastOccupancy,
                                warning: now - audibleAt > 5 ? "Selected process is silent. Play audio there to verify the process and permission." : ""))
        lastOccupancy = 0
    }

    func performance(_ values: [String: Double]) throws {
        guard running, let pipeline else { return }
        let (micReading, appReading, _) = annotatedReadings(for: pipeline)
        var metrics = values
        metrics["micDroppedFrames"] = Double(micReading.droppedFrames)
        metrics["appDroppedFrames"] = Double(appReading.droppedFrames)
        metrics["micBufferFraction"] = micReading.occupancy
        metrics["appBufferFraction"] = appReading.occupancy
        metrics["micMaxCallbackMS"] = micReading.maxCallbackMS
        metrics["appMaxCallbackMS"] = appReading.maxCallbackMS
        metrics["micDiscontinuities"] = Double(micReading.discontinuities)
        metrics["appDiscontinuities"] = Double(appReading.discontinuities)
        metrics["micPreRollMS"] = micReading.preRollMS
        metrics["appPreRollMS"] = appReading.preRollMS
        metrics["activeSeconds"] = accumulated + now - began
        if let d = pipeline.driftMS { metrics["relativeDriftMS"] = d }
        if let o = pipeline.startupOffsetMS { metrics["startupOffsetMS"] = o }
        try pipeline.performance(metrics)
    }

    func suspend(_ reason: String, continuing: Bool = true) throws {
        guard running else { return }
        timer?.cancel()
        timer = nil
        hardware.stop()
        accumulated += now - began
        running = false
        defer {
            let micEnd = hardware.stats(microphone: true)
            let appEnd = hardware.stats(microphone: false)
            previousMicDrops += micEnd.dropped
            previousSystemDrops += appEnd.dropped
            peakMicCallbackMS = max(peakMicCallbackMS, micEnd.maxCallbackMS)
            peakSystemCallbackMS = max(peakSystemCallbackMS, appEnd.maxCallbackMS)
            folded = true
        }
        var drainError: Error?
        do {
            try drain()
            publish()
            if let pipeline {
                let (micReading, appReading, _) = annotatedReadings(for: pipeline)
                var stats: [String: Double] = [
                    "activeSeconds": accumulated,
                    "micDroppedFrames": Double(micReading.droppedFrames),
                    "appDroppedFrames": Double(appReading.droppedFrames),
                    "micMaxCallbackMS": micReading.maxCallbackMS,
                    "appMaxCallbackMS": appReading.maxCallbackMS,
                    "micDiscontinuities": Double(micReading.discontinuities),
                    "appDiscontinuities": Double(appReading.discontinuities),
                    "micPreRollMS": micReading.preRollMS,
                    "appPreRollMS": appReading.preRollMS
                ]
                if let d = pipeline.driftMS { stats["relativeDriftMS"] = d }
                if let o = pipeline.startupOffsetMS { stats["startupOffsetMS"] = o }
                try pipeline.performance(stats)
            }
        } catch { drainError = error }
        // Close the epoch even if the final drain or diagnostic write failed.
        if continuing, let pipeline {
            do { try pipeline.boundary(reason) }
            catch {
                recoveryError = error
                chunkScheduler?.markBoundary(reason, pause: true)
                throw error
            }
        }
        if let drainError { throw drainError }
    }

    @discardableResult
    func finish(_ reason: String, telemetry: TelemetrySummary = TelemetrySummary()) throws -> SessionSummary? {
        guard let pipeline else { return nil }
        defer { self.pipeline = nil; update = nil; failure = nil; hardware.diagnostic = nil }
        var firstError: Error?
        do { try suspend(reason, continuing: false) } catch { firstError = error }
        let (micReading, appReading, _) = annotatedReadings(for: pipeline)
        let finalReason = firstError?.localizedDescription ?? reason
        var summary = SessionSummary(
            reason: finalReason,
            activeSeconds: accumulated,
            mic: micReading,
            system: appReading,
            startupOffsetMS: pipeline.startupOffsetMS,
            finalDriftMS: pipeline.driftMS,
            peakAbsDriftMS: peakAbsDriftMS,
            peakBufferOccupancy: peakOccupancy,
            telemetry: telemetry
        )
        do { try pipeline.finish(finalReason, summary: summary) } catch { firstError = firstError ?? error }
        chunkScheduler?.finish()
        chunkScheduler = nil
        summary.mic.outputFrames = pipeline.mic.outputFrames
        summary.system.outputFrames = pipeline.system.outputFrames
        lastSummary = summary
        if let firstError { throw firstError }
        return summary
    }
}
