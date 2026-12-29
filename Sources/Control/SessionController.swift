import AppKit
import AVFoundation
import Combine

private struct TelemetryAccumulator {
    private var cpuSum = 0.0
    private var cpuCount = 0
    private var cpuPeak: Double?
    private var memSum = 0.0
    private var memCount = 0
    private var memPeak: Double?
    private var peakThermalRaw = -1
    private var peakThermal = "Unknown"

    mutating func reset() {
        cpuSum = 0; cpuCount = 0; cpuPeak = nil
        memSum = 0; memCount = 0; memPeak = nil
        peakThermalRaw = -1; peakThermal = "Unknown"
    }

    mutating func record(cpu: Double?, footprint: Double?, thermal: ProcessInfo.ThermalState, label: String) {
        if let cpu, cpu.isFinite {
            cpuSum += cpu
            cpuCount += 1
            cpuPeak = max(cpuPeak ?? cpu, cpu)
        }
        if let footprint, footprint.isFinite {
            memSum += footprint
            memCount += 1
            memPeak = max(memPeak ?? footprint, footprint)
        }
        if thermal.rawValue > peakThermalRaw {
            peakThermalRaw = thermal.rawValue
            peakThermal = label
        }
    }

    func summary() -> TelemetrySummary {
        TelemetrySummary(
            sampleCount: max(cpuCount, memCount),
            cpuMeanPercent: cpuCount > 0 ? cpuSum / Double(cpuCount) : nil,
            cpuPeakPercent: cpuPeak,
            footprintMeanMB: memCount > 0 ? memSum / Double(memCount) : nil,
            footprintPeakMB: memPeak,
            peakThermal: peakThermal,
            peakThermalRaw: peakThermalRaw
        )
    }
}

@MainActor
final class SessionController: ObservableObject {
    @Published var inputs: [InputChoice] = []
    @Published var applications: [AppChoice] = []
    @Published var input: UInt32?
    @Published var process: Int32?
    @Published var consent = false
    @Published var save = false
    @Published private(set) var finalizingTranscript = false
    @Published var retainTranscript = false
    private(set) var keepCurrentTranscript = false
    private(set) var closingCaptureJournal = false
    var onCaptureClosed: (() -> Void)?
    var onCaptureBegin: (() -> Void)?
    var onCriticalMemory: (() -> Void)?
    var onRecordingDeleted: ((UUID) -> Void)?
    var onDuration: ((Double) -> Void)?
    @Published var phase = SessionPhase.idle
    @Published var message = ""
    @Published var micPermission = "Unchecked"
    @Published var systemPermission = "Checked by macOS on start"
    @Published var directory: URL?
    @Published var lastSummary: SessionSummary?

    // Isolated high-frequency/periodic stores so steady-state recording never
    // invalidates App/MenuBarExtra or the static CaptureWindow chrome.
    let transcript: TranscriptWorkspace
    let telemetry = ProcessTelemetry()
    let live = LiveCaptureState()
    let liveDiagnostics = LiveDiagnosticsState()
    let clock = ElapsedClock()

    // Non-publishing convenience accessors for tests and diagnostics.
    private(set) var elapsed = 0.0
    var mic: StreamReading { live.signals.mic }
    var system: StreamReading { live.signals.system }
    var driftMS: Double? { liveDiagnostics.reading.driftMS }
    var startupOffsetMS: Double? { liveDiagnostics.reading.startupOffsetMS }
    var dropped: UInt64 { liveDiagnostics.reading.micDropped + liveDiagnostics.reading.systemDropped }
    var occupancy: Double { liveDiagnostics.reading.occupancy }

    private let queue = DispatchQueue(label: "local.meetingengine.processing", qos: .userInitiated)
    private let worker: RecordingWorker
    private let listInputs: () -> [InputChoice]
    private let listApplications: () -> [AppChoice]
    private let permissions: PermissionManager
    private var memoryPressure: DispatchSourceMemoryPressure?
    private var constrained = false
    private var observations = Set<AnyCancellable>()
    private var generation = UUID()
    private var lastTelemetry = -Double.infinity
    private var lastDiagnosticsUI = -Double.infinity
    private var sampler = PerformanceSampler()
    private var telemetryAccumulator = TelemetryAccumulator()
    private var selected: AppChoice?
    private var output: UInt32?
    private var didSelectDefault = false
    private var lastPermission: AVAuthorizationStatus { permissions.status() }

    init(permissions: PermissionManager = PermissionManager(), hardware: CaptureSource = HardwareCapture(), monitor: Bool = true,
         transcript: TranscriptWorkspace? = nil,
         listInputs: @escaping () -> [InputChoice] = CaptureDevices.inputs,
         listApplications: @escaping () -> [AppChoice] = CaptureDevices.applications) {
        self.listInputs = listInputs
        self.listApplications = listApplications
        self.transcript = transcript ?? TranscriptWorkspace()
        self.permissions = permissions
        worker = RecordingWorker(queue: queue, hardware: hardware)
        self.transcript.$finishing.removeDuplicates().sink { [weak self] finishing in
            self?.finalizingTranscript = finishing
        }.store(in: &observations)
        guard monitor else { return }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            self?.constrained = self?.memoryPressure?.data.contains(.normal) != true
            if self?.memoryPressure?.data.contains(.critical) == true {
                self?.transcript.criticalMemoryPressure()
                self?.onCriticalMemory?()
            }
        }
        memoryPressure = pressure
        pressure.resume()
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.willSleepNotification).sink { [weak self] _ in
            self?.interrupt("Mac is going to sleep. Resume explicitly after wake.")
        }.store(in: &observations)
        center.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            self?.refresh()
        }.store(in: &observations)
        Timer.publish(every: 1, tolerance: 0.12, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tick() }.store(in: &observations)
        queue.async {
            do {
                let recovered = try AudioPipeline.recoverInterruptedSessions()
                if let last = recovered.last {
                    DispatchQueue.main.async {
                        if self.phase == .idle {
                            self.directory = last
                            self.message = "Recovered interrupted recording. Reveal it to inspect the session."
                        }
                    }
                }
            } catch {
                DispatchQueue.main.async { self.message = "Session recovery: " + error.localizedDescription }
            }
        }
    }

    func refresh() {
        let availableInputs = listInputs()
        if inputs != availableInputs { inputs = availableInputs }
        let oldChoice = applications.first { $0.id == process }
        let availableApps = listApplications()
        if applications != availableApps { applications = availableApps }
        if phase.canStart {
            if !didSelectDefault {
                input = CaptureDevices.defaultInput()
                didSelectDefault = input != nil
            }
            if input != nil, !inputs.contains(where: { $0.id == input }) { input = nil }
            if let oldChoice, !applications.contains(oldChoice) { process = nil }
        }
        refreshPermission()
    }

    private func refreshPermission() {
        let label: String
        switch lastPermission {
        case .authorized: label = "Allowed"
        case .denied: label = "Denied"
        case .restricted: label = "Restricted"
        case .notDetermined: label = "Requested on start"
        @unknown default: label = "Unknown"
        }
        if micPermission != label { micPermission = label }
    }

    private func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    private func applySnapshot(_ snapshot: CaptureSnapshot, updateWarning: Bool, forceDiagnostics: Bool = false) {
        let nextSignals = LiveSignalsSnapshot(mic: snapshot.mic, system: snapshot.system)
        if live.signals != nextSignals { live.signals = nextSignals }
        let nextDiag = LiveDiagnosticsSnapshot(
            driftMS: snapshot.drift,
            startupOffsetMS: snapshot.startupOffsetMS,
            micDropped: snapshot.mic.droppedFrames,
            micDiscontinuities: snapshot.mic.discontinuities,
            systemDropped: snapshot.system.droppedFrames,
            systemDiscontinuities: snapshot.system.discontinuities,
            micPreRollFrames: snapshot.mic.preRollFrames,
            micPreRollMS: snapshot.mic.preRollMS,
            systemPreRollFrames: snapshot.system.preRollFrames,
            systemPreRollMS: snapshot.system.preRollMS,
            occupancy: snapshot.occupancy
        )
        let now = ProcessInfo.processInfo.systemUptime
        let importantChange = nextDiag.micDropped != liveDiagnostics.reading.micDropped
            || nextDiag.systemDropped != liveDiagnostics.reading.systemDropped
            || nextDiag.micDiscontinuities != liveDiagnostics.reading.micDiscontinuities
            || nextDiag.systemDiscontinuities != liveDiagnostics.reading.systemDiscontinuities
            || (liveDiagnostics.reading.startupOffsetMS == nil && nextDiag.startupOffsetMS != nil)
        if forceDiagnostics || importantChange || now - lastDiagnosticsUI >= 0.5 {
            lastDiagnosticsUI = now
            if liveDiagnostics.reading != nextDiag { liveDiagnostics.reading = nextDiag }
        }
        elapsed = snapshot.elapsed
        clock.update(elapsed: snapshot.elapsed)
        if updateWarning, phase == .recording, message != snapshot.warning {
            message = snapshot.warning
        }
    }

    func start() {
        guard phase.canStart, !transcript.active, !transcript.finishing, consent, let input, let process,
              let source = inputs.first(where: { $0.id == input }),
              let app = applications.first(where: { $0.id == process }) else { return }
        guard transcript.canBegin else {
            message = "Load the selected model or turn off local transcription to record audio only."
            return
        }
        closingCaptureJournal = false
        keepCurrentTranscript = retainTranscript
        retainTranscript = false
        onCaptureBegin?()
        transcript.clearDisplay()
        selected = app
        generation = UUID()
        let token = generation
        phase = .checkingPermissions
        message = ""
        elapsed = 0
        clock.update(elapsed: 0)
        live.signals = LiveSignalsSnapshot()
        liveDiagnostics.reading = LiveDiagnosticsSnapshot()
        lastDiagnosticsUI = -Double.infinity
        telemetryAccumulator.reset()
        directory = nil
        lastSummary = nil
        let saving = save
        save = false
        Task {
            let authorized = await permissions.authorizeMicrophone()
            guard generation == token else { return }
            refreshPermission()
            guard authorized else {
                onCaptureClosed?()
                phase = .failed
                consent = false
                message = "Microphone access is required. Review Microphone in Privacy & Security, then retry."
                return
            }
            phase = .preparing
            let scheduler = transcript.begin(token)
            let worker = self.worker
            queue.async {
                do {
                    worker.chunkScheduler = scheduler
                    try worker.prepare(save: saving, input: "\(source.name) [\(input)]", application: "\(app.name) [PID \(process)]")
                    let folder = worker.lastDirectory
                    DispatchQueue.main.async {
                        guard self.generation == token else { return }
                        self.directory = folder
                        self.phase = .ready
                        self.activate(input, app, token)
                    }
                } catch { self.report(error, token: token) }
            }
        }
    }

    private func activate(_ input: UInt32, _ process: AppChoice, _ token: UUID) {
        let worker = self.worker
        output = CaptureDevices.defaultOutput()
        systemPermission = "macOS checks the selected tap on start"
        let resuming = phase == .recovering
        let uiSlot = DispatchSemaphore(value: 1)
        queue.async {
            worker.update = { snapshot in
                guard uiSlot.wait(timeout: .now()) == .success else { return }
                DispatchQueue.main.async {
                    defer { uiSlot.signal() }
                    guard self.generation == token else { return }
                    self.applySnapshot(snapshot, updateWarning: true)
                }
            }
            worker.failure = { error in
                DispatchQueue.main.async {
                    if self.generation == token { self.interrupt(error.localizedDescription) }
                }
            }
            do {
                try worker.activate(input: input, process: process)
                let settledOutput = CaptureDevices.defaultOutput()
                DispatchQueue.main.async {
                    guard self.generation == token else { return }
                    // Record the settled output device after startup negotiation (e.g., Bluetooth HFP settle)
                    // and baseline telemetry so the first active interval measures steady capture.
                    self.output = settledOutput
                    _ = self.sampler.read()
                    self.lastTelemetry = ProcessInfo.processInfo.systemUptime
                    self.phase = .recording
                    if resuming { self.transcript.paused(false) }
                    self.systemPermission = "Tap started · verify the application meter"
                    if !self.message.isEmpty { self.message = "" }
                }
            } catch { self.report(error, token: token) }
        }
    }

    func toggleTranscriptionPause() {
        guard phase == .recording, transcript.active, !transcript.finishing else { return }
        let paused = transcript.toggleRecognizerPause()
        let worker = self.worker
        queue.async { worker.setTranscriptionPaused(paused) }
    }

    func pause() { suspend(.paused, reason: "Paused by user") }

    private func interrupt(_ reason: String) {
        if [.ready, .preparing, .checkingPermissions, .recovering].contains(phase) {
            stop(reason: reason)
        } else { suspend(.interrupted, reason: reason) }
    }

    private func suspend(_ next: SessionPhase, reason: String) {
        guard phase == .recording else { return }
        recordFinalActiveTelemetryIfNeeded()
        phase = next
        transcript.paused(true)
        message = reason
        let worker = self.worker, token = generation
        queue.async {
            do { try worker.suspend(reason) } catch { self.report(error, token: token) }
        }
    }

    func resume() {
        guard phase.canResume, let input, let selected else { return }
        refresh()
        guard inputs.contains(where: { $0.id == input }), applications.contains(selected),
              lastPermission == .authorized else {
            message = "The original sources and microphone permission must be available. Stop to choose new sources."
            return
        }
        phase = .recovering
        activate(input, selected, generation)
    }

    private func recordFinalActiveTelemetryIfNeeded() {
        guard phase == .recording else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsedSinceLast = now - lastTelemetry
        // Avoid short-interval (<0.5 s) division spikes unless no active sample exists yet.
        guard telemetryAccumulator.summary().sampleCount == 0 || elapsedSinceLast >= 0.5 else { return }
        lastTelemetry = now
        let values = sampler.read()
        let thermalValue = ProcessInfo.processInfo.thermalState
        let label = thermalLabel(thermalValue)
        let reading = ProcessTelemetry.Reading(cpu: values.cpu, footprint: values.memory, thermal: label)
        if telemetry.reading != reading { telemetry.reading = reading }
        telemetryAccumulator.record(cpu: values.cpu, footprint: values.memory, thermal: thermalValue, label: label)
    }

    func stop() { stop(reason: "Stopped by user") }

    private func stop(reason: String) {
        guard !phase.canStart, phase != .stopping else { return }
        recordFinalActiveTelemetryIfNeeded()
        let telemetrySummary = telemetryAccumulator.summary()
        generation = UUID()
        let worker = self.worker
        let awaitingPermission = phase == .checkingPermissions
        phase = .stopping
        consent = false
        queue.async {
            do {
                // Accept the final drained snapshot before the completion transition.
                worker.update = { snapshot in
                    DispatchQueue.main.async {
                        self.applySnapshot(snapshot, updateWarning: false, forceDiagnostics: true)
                    }
                }
                let summary = try worker.finish(reason, telemetry: telemetrySummary)
                let directory = awaitingPermission ? nil : worker.lastDirectory
                DispatchQueue.main.async {
                    self.directory = directory
                    self.lastSummary = summary
                    self.onDuration?(summary?.activeSeconds ?? 0)
                    self.finishTranscriptAndJournal()
                    self.phase = .completed
                    self.message = reason
                }
            } catch {
                let summary = worker.lastSummary
                DispatchQueue.main.async {
                    self.lastSummary = summary
                    self.onDuration?(summary?.activeSeconds ?? 0)
                    self.finishTranscriptAndJournal()
                    self.phase = .failed
                    self.message = error.localizedDescription
                }
            }
        }
    }

    nonisolated private func report(_ error: Error, token: UUID) {
        DispatchQueue.main.async {
            guard self.generation == token else { return }
            self.recordFinalActiveTelemetryIfNeeded()
            let telemetrySummary = self.telemetryAccumulator.summary()
            self.generation = UUID()
            self.phase = .stopping
            self.consent = false
            let worker = self.worker
            self.queue.async {
                var detail = error.localizedDescription
                do { _ = try worker.finish(detail, telemetry: telemetrySummary) } catch { detail += " · " + error.localizedDescription }
                let result = detail, folder = worker.lastDirectory, summary = worker.lastSummary
                let permissionHint = (error as? CaptureError)?.isPermissionRelated ?? true
                DispatchQueue.main.async {
                    self.phase = .failed
                    if permissionHint {
                        self.systemPermission = "Review System Audio Recording in Privacy & Security"
                    }
                    self.message = result
                    self.directory = folder
                    self.onDuration?(summary?.activeSeconds ?? 0)
                    self.finishTranscriptAndJournal()
                    self.lastSummary = summary
                }
            }
        }
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if phase != .recording, now - lastTelemetry < 4.9 { return }
        if phase == .recording, now - lastTelemetry < 0.5 { return }
        lastTelemetry = now
        let values = sampler.read()
        let info = ProcessInfo.processInfo
        let thermalValue = info.thermalState
        let label = thermalLabel(thermalValue)
        let reading = ProcessTelemetry.Reading(cpu: values.cpu, footprint: values.memory, thermal: label)
        if telemetry.reading != reading { telemetry.reading = reading }
        guard phase == .recording else { return }
        telemetryAccumulator.record(cpu: values.cpu, footprint: values.memory, thermal: thermalValue, label: label)
        refreshPermission()
        if lastPermission != .authorized { interrupt("Microphone permission changed."); return }
        if let input, !CaptureDevices.isInputAlive(input) { interrupt("Selected microphone disconnected."); return }
        if let process, kill(process, 0) != 0 && errno == ESRCH { interrupt("Selected application exited. Stop and select its new process."); return }
        if output != CaptureDevices.defaultOutput() { interrupt("Output device changed. Check the route before resuming."); return }
        let worker = self.worker, token = generation
        var metrics = ["thermalState": Double(thermalValue.rawValue), "lowPowerMode": info.isLowPowerModeEnabled ? 1.0 : 0,
                       "physicalMemoryMB": Double(info.physicalMemory) / 1e6]
        metrics["cpuPercent"] = values.cpu
        metrics["footprintMB"] = values.memory
        let interval = constrained || thermalValue.rawValue >= 2 || info.isLowPowerModeEnabled ? 0.5 : 0.125
        let sample = metrics
        queue.async {
            worker.displayInterval = interval
            do { try worker.performance(sample) } catch { self.report(error, token: token) }
        }
    }

    func reveal() {
        if let directory { NSWorkspace.shared.activateFileViewerSelecting([directory]) }
    }

    func deleteRecording() {
        guard !transcript.finishing else {
            message = "Wait for the transcript to finish before deleting this recording."
            return
        }
        guard phase.canStart, let directory else { return }
        do {
            try AudioPipeline.deleteSession(at: directory)
            if let id = UUID(uuidString: directory.lastPathComponent) { onRecordingDeleted?(id) }
            self.directory = nil
            message = "Recording deleted."
        } catch { message = error.localizedDescription }
    }

    func shutdown() {
        let telemetrySummary = telemetryAccumulator.summary()
        generation = UUID()
        let worker = self.worker
        let finalSeconds: Double? = queue.sync {
            do { return try worker.finish("Application quit", telemetry: telemetrySummary)?.activeSeconds }
            catch { NSLog("Diagnostic finalization failed"); return worker.lastSummary?.activeSeconds }
        }
        if !phase.canStart, let finalSeconds { onDuration?(finalSeconds) }
        finishTranscriptAndJournal()
    }

    private func finishTranscriptAndJournal() {
        closingCaptureJournal = true
        if transcript.active { transcript.finish() } else { onCaptureClosed?() }
    }
}
