"""Builds the echo probe and runs it on transcripts. Shared by the echo scripts."""
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "DerivedData/EchoProbe"
PREVIOUS = "87ac513"  # the filter that hid parts of sentences and ignored where words divide


def build():
    OUT.mkdir(parents=True, exist_ok=True)
    old = subprocess.run(["git", "show", f"{PREVIOUS}:./Sources/Speakers/TranscriptEcho.swift"], cwd=ROOT,
                         check=True, capture_output=True, text=True).stdout
    (OUT / "Previous.swift").write_text(old.replace("enum TranscriptEcho", "enum PreviousTranscriptEcho"))
    subprocess.run(["xcrun", "swiftc", "-O", "-D", "PREVIOUS", "-parse-as-library", "-module-cache-path", OUT / "cache",
                    ROOT / "Sources/Transcription/TranscriptionTypes.swift", ROOT / "Sources/Speakers/TranscriptEcho.swift",
                    OUT / "Previous.swift", ROOT / "Scripts/EchoProbe/Probe.swift", "-o", OUT / "probe"], check=True)


def hidden(meetings, *tolerances):
    """meetings: lists of {mic, start, end, text}. Returns {version: [set of line indices per meeting]}."""
    with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
        json.dump(meetings, f)
        f.flush()
        rows = json.loads(subprocess.run([OUT / "probe", f.name, *map(str, tolerances)], check=True, capture_output=True).stdout)
    return {version: [set(row[version]) for row in rows] for version in rows[0]}
