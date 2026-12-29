import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "DerivedData/RealSpeech"
DOWNLOADS = OUT / "downloads"
AUDIO = OUT / "audio"


def save(name, samples):
    AUDIO.mkdir(parents=True, exist_ok=True)
    path = AUDIO / f"{name}.pcm"
    path.write_bytes(samples.astype("<i2").tobytes())
    return {"file": path.name, "sha256": hashlib.sha256(path.read_bytes()).hexdigest(), "seconds": round(len(samples) / 16000, 2)}
