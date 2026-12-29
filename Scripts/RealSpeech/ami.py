"""Ten minutes of each AMI meeting, with the words people really said. Reads only what is on disk.

AMI Meeting Corpus, University of Edinburgh and partners, CC BY 4.0."""
import html
import re
import wave
import zipfile

import numpy as np

from common import DOWNLOADS, ROOT, save

RATE = 16000
# Settings were chosen while listening to other minutes of the "seen" meetings.
MEETINGS = {"ES2004c": ("seen", 900), "TS3003b": ("seen", 900), "EN2002b": ("seen", 900), "IS1009a": ("seen", 0),
            "TS3003a": ("held-out", 900), "ES2004b": ("held-out", 900)}
SECONDS = 600


def said(meeting):
    """Every word with a time, in the order the words began."""
    out = []
    with zipfile.ZipFile(DOWNLOADS / "ami-text/ami_public_manual_1.6.2.zip") as z:
        for name in sorted(n for n in z.namelist() if n.startswith(f"words/{meeting}.")):
            for number, (attributes, word) in enumerate(re.findall(r"<w ([^>]*)>([^<]*)</w>", z.read(name).decode("latin-1"))):
                a = dict(re.findall(r'([\w:]+)="([^"]*)"', attributes))
                if a.get("punc") == "true" or "starttime" not in a or "endtime" not in a:
                    continue
                out.append({"speaker": name.split(".")[1], "start": float(a["starttime"]), "end": float(a["endtime"]),
                            "order": number, "word": html.unescape(word), "broken": a.get("trunc") == "true"})
    return sorted(out, key=lambda w: (w["start"], w["speaker"], w["order"]))


def alone(rows):
    """Marks words during which nobody else spoke. Hesitations and broken words of others count as speech."""
    for w in rows:
        w["alone"] = not any(o["speaker"] != w["speaker"] and o["start"] < max(w["end"], w["start"] + 0.01) and o["end"] > w["start"]
                             for o in rows if abs(o["start"] - w["start"]) < 15)
    return rows


def prepare():
    rows = []
    for meeting, (kind, start) in MEETINGS.items():
        inside = [w for w in alone(said(meeting)) if start <= (w["start"] + w["end"]) / 2 < start + SECONDS]
        reference = [[w["word"], round(w["start"] - start, 2), w["alone"]] for w in inside if not w["broken"]]
        data = np.frombuffer((ROOT / f"DerivedData/SpeakerProbe/fixtures-real/{meeting}.pcm").read_bytes(), "<i2")
        cut = slice(start * RATE, (start + SECONDS) * RATE)
        about = {"set": kind, "meeting": meeting, "from": start, "reference": reference}
        rows.append({**save(f"ami-{meeting}-headset", data[cut]), "microphone": "headsets, mixed", **about})
        room = DOWNLOADS / f"ami-room/{meeting}.Array1-01.wav"
        if kind == "held-out" and room.exists():
            with wave.open(str(room)) as f:
                assert (f.getframerate(), f.getnchannels(), f.getsampwidth()) == (RATE, 1, 2)
                f.setpos(start * RATE)
                far = np.frombuffer(f.readframes(SECONDS * RATE), "<i2")
            rows.append({**save(f"ami-{meeting}-room", far), "microphone": "one, on the table", **about})
    return rows
