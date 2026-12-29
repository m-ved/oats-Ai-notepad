import AVFoundation
import Foundation
import SoundAnalysis

/// Decides, for each quarter second of audio, whether it goes to the recognizer.
protocol ExperimentGate: AnyObject, Sendable {
    func isSpeech(_ chunk: AudioChunk) -> Bool
    /// Whether the last chunk was a pause, where a window may end.
    var isPause: Bool { get }
}

/// Loudness against the quietest moment of the last ten seconds. With `hold`, speech that has
/// started continues until the sound falls below a lower level.
final class LevelGate: ExperimentGate, @unchecked Sendable {
    private let minimum: Double, maximum: Double, multiple: Double, hold: Double?
    private var recent: [Double] = []
    private var speaking = false
    var isPause: Bool { !speaking }
    init(minimum: Double, maximum: Double, multiple: Double, hold: Double? = nil) {
        self.minimum = minimum
        self.maximum = maximum
        self.multiple = multiple
        self.hold = hold
    }
    func isSpeech(_ chunk: AudioChunk) -> Bool {
        recent.append(chunk.rmsLevel)
        if recent.count > 40 { recent.removeFirst() }
        let factor = speaking ? hold ?? multiple : multiple
        let least = speaking && hold != nil ? minimum / 2 : minimum
        speaking = !chunk.isSilence && chunk.rmsLevel >= min(maximum, max(least, factor * recent.min()!))
        return speaking
    }
}

/// Everything except digital silence.
/// With `pauses`, that gate only tells where a window may end.
final class OpenGate: ExperimentGate, @unchecked Sendable {
    private let pauses: LevelGate?
    private(set) var isPause = false
    init(pauses: LevelGate? = nil) { self.pauses = pauses }
    func isSpeech(_ chunk: AudioChunk) -> Bool {
        let sound = !chunk.isSilence && chunk.rmsLevel > 0.00005
        isPause = !sound || pauses.map { !$0.isSpeech(chunk) } ?? false
        return sound
    }
}

/// Apple's built-in sound classifier, which ships with macOS and runs offline. It looks at the last
/// second and gives a confidence for "speech" four times a second.
final class SoundGate: NSObject, ExperimentGate, SNResultsObserving, @unchecked Sendable {
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let analyzer: SNAudioStreamAnalyzer
    private let needed: Double, gain: Bool
    private var position: AVAudioFramePosition = 0
    private var confidence = 0.0
    private let lock = NSLock()
    private var peak: Float = 0
    private(set) var isPause = true

    init(confidence: Double, gain: Bool) throws {
        needed = confidence
        self.gain = gain
        analyzer = SNAudioStreamAnalyzer(format: format)
        super.init()
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        request.windowDuration = CMTime(seconds: 1, preferredTimescale: 16_000)
        request.overlapFactor = 0.75
        try analyzer.add(request, withObserver: self)
    }
    func request(_ request: any SNRequest, didProduce result: any SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        let value = result.classification(forIdentifier: "speech")?.confidence ?? 0
        lock.withLock { confidence = value }
    }
    func isSpeech(_ chunk: AudioChunk) -> Bool {
        var samples = chunk.float32Samples()
        if gain { // a slow automatic level, so that a quiet room is not taken for no speech
            peak = max(samples.reduce(0) { max($0, abs($1)) }, peak * 0.99)
            let factor = min(30, 0.3 / max(peak, 0.001))
            samples = samples.map { max(-1, min(1, $0 * factor)) }
        }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        analyzer.analyze(buffer, atAudioFramePosition: position)
        position += AVAudioFramePosition(samples.count)
        isPause = chunk.isSilence || lock.withLock { confidence } < needed
        return !isPause
    }
}
