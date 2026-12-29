"""Compiles the probe from the app's own committed sources, plus the earlier six-second session."""
import hashlib
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "DerivedData/WindowProbe"
PRODUCTS = ROOT / "DerivedData/Build/Products/Release"
SPEAKER = ROOT / "DerivedData/SpeakerProbe"  # SpeakerKit, built by Scripts/SpeakerProbe/run.sh
SIX_SECOND = "10a4bbe"  # the last revision that cut speech every six seconds
LEVEL_GATED = "87ac513"  # the last revision that recognized only audio above a loudness level


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True, text=True).stdout


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def build():
    OUT.mkdir(parents=True, exist_ok=True)
    tracked = [ROOT / line for line in git("ls-files", "Sources").splitlines() if line.endswith(".swift")]
    sources = []
    for path in tracked:
        if path.name == "MeetingEngineApp.swift":  # the probe has its own entry point
            copy = OUT / path.name
            copy.write_text(path.read_text().replace("@main\n", ""))
            path = copy
        sources.append(path)
    earlier = []
    for revision, name in ((SIX_SECOND, "SixSecondSession"), (LEVEL_GATED, "LevelGatedSession")):
        old = git("show", f"{revision}:./Sources/Transcription/WindowedTranscriptionSession.swift")
        start = old.index("/// All decoder offsets")
        old = old[:start] + old[old.index("}\n", start) + 2:]  # the span type is unchanged and shared
        earlier.append(OUT / f"{name}.swift")
        earlier[-1].write_text(old.replace("WindowedTranscriptionSession", name))
    ring = OUT / "CaptureRing.o"
    subprocess.run(["xcrun", "clang", "-O2", "-target", "arm64-apple-macos14.2", "-c", ROOT / "Sources/Ring/CaptureRing.c", "-o", ring], check=True)
    binary = OUT / "probe.new"
    failed = subprocess.run(["xcrun", "swiftc", "-O", "-wmo", "-suppress-warnings", "-enable-bare-slash-regex", "-parse-as-library", "-target", "arm64-apple-macos14.2",
                    "-module-name", "WindowProbe", "-module-cache-path", OUT / "cache", "-I", PRODUCTS, "-I", SPEAKER,
                    "-I", ROOT / "Sources/Ring", *sources, *earlier, ROOT / "Scripts/WindowProbe/Probe.swift",
                    PRODUCTS / "WhisperKit.o", PRODUCTS / "ArgmaxCore.o", SPEAKER / "SpeakerKit.o", ring, "-o", binary]).returncode
    if failed:
        sys.exit("The probe did not compile.")
    return binary.replace(OUT / "probe")  # a new file, so a running probe is not disturbed


if __name__ == "__main__":
    print(build())
