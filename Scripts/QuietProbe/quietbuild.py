"""Compiles the quiet-speech probe: the app's provider, and a copy of the live session with the
parts under test made replaceable. The copy is cut from a pinned revision, so results stay
comparable when the app changes."""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scripts/WindowProbe"))
from build import PRODUCTS, SPEAKER, git, sha  # noqa: F401

OUT = ROOT / "DerivedData/QuietProbe"
BASE = "87ac513"  # the live session before this work
PATCHES = [
    ("actor WindowedTranscriptionSession", "actor ExperimentSession"),
    ("    private let quietestSpeech: Double\n    private static let loudestThreshold = 0.005\n    private var recentLevels: [Double] = []\n",
     "    private let gate: any ExperimentGate\n    private let leadFrames: Int, leastFrames: Int\n    private var heard = false\n    /// The end of the last window, when the next one follows it without a gap.\n    private var lead: [Float] = []\n"),
    ("speechLevel: Double = 0.002, decode:", "gate: any ExperimentGate, leadSeconds: Double = 0, leastSeconds: Double = 0, decode:"),
    ("        quietestSpeech = speechLevel\n", "        self.gate = gate\n        leadFrames = Int(leadSeconds * Double(Self.rate))\n        leastFrames = Int(leastSeconds * Double(Self.rate))\n"),
    ("""        recentLevels.append(chunk.rmsLevel)
        if recentLevels.count > 40 { recentLevels.removeFirst() }
        let threshold = min(Self.loudestThreshold, max(quietestSpeech, 3 * (recentLevels.min() ?? 0)))
        return EnergyVoiceActivityDetector(rmsThreshold: threshold).detectSpeech(in: chunk)
""", "        gate.isSpeech(chunk)\n"),
    ("        let spans = try await decode(audio, configuration)\n",
     """        let shift = Double(lead.count) / Double(Self.rate)
        let spans = try await decode(lead + audio, configuration).filter { ($0.start + $0.end) / 2 >= shift }.map {
            DecodedSpeechSpan(start: $0.start - shift, end: $0.end - shift, text: $0.text, language: $0.language)
        }
"""),
    ("        samples.removeSubrange(..<used)\n", "        lead = used < samples.count ? Array(samples[..<used].suffix(leadFrames)) : []\n        samples.removeSubrange(..<used)\n"),
    # A gate can keep audio and still call it a pause. A pause ends a window only after some speech and `leastSeconds`.
    ("            trailingSilence = speech ? 0 : trailingSilence + count\n",
     "            let pause = gate.isPause\n            if !pause { heard = true }\n            trailingSilence = pause ? trailingSilence + count : 0\n"),
    ("            if trailingSilence >= silenceFrames {\n", "            if trailingSilence >= silenceFrames, !speech || (heard && samples.count >= leastFrames) {\n"),
    ("        trailingSilence = min(trailingSilence, samples.count)\n", "        trailingSilence = min(trailingSilence, samples.count)\n        heard = false\n"),
]


def session():
    text = git("show", f"{BASE}:./Sources/Transcription/WindowedTranscriptionSession.swift")
    start = text.index("/// All decoder offsets")
    text = text[:start] + text[text.index("}\n", start) + 2:]  # the span type is shared with the app
    for old, new in PATCHES:
        if text.count(old) != 1:
            sys.exit(f"The pinned session no longer matches: {old[:60]}")
        text = text.replace(old, new)
    return text


def build():
    OUT.mkdir(parents=True, exist_ok=True)
    sources = []
    for line in git("ls-files", "Sources").splitlines():
        path = ROOT / line
        if path.name == "MeetingEngineApp.swift":
            copy = OUT / path.name
            copy.write_text(path.read_text().replace("@main\n", ""))
            path = copy
        if path.suffix == ".swift":
            sources.append(path)
    copy = OUT / "ExperimentSession.swift"
    copy.write_text(session())
    ring, binary = OUT / "CaptureRing.o", OUT / "probe.new"
    subprocess.run(["xcrun", "clang", "-O2", "-target", "arm64-apple-macos14.2", "-c", ROOT / "Sources/Ring/CaptureRing.c", "-o", ring], check=True)
    if subprocess.run(["xcrun", "swiftc", "-O", "-wmo", "-suppress-warnings", "-enable-bare-slash-regex", "-parse-as-library", "-target", "arm64-apple-macos14.2",
                       "-module-name", "QuietProbe", "-module-cache-path", OUT / "cache", "-I", PRODUCTS, "-I", SPEAKER, "-I", ROOT / "Sources/Ring",
                       *sources, copy, *sorted(Path(__file__).parent.glob("*.swift")), PRODUCTS / "WhisperKit.o", PRODUCTS / "ArgmaxCore.o",
                       SPEAKER / "SpeakerKit.o", ring, "-o", binary]).returncode:
        sys.exit("The probe did not compile.")
    return binary.replace(OUT / "probe")  # a new file, so a running probe is not disturbed


if __name__ == "__main__":
    print(build())
