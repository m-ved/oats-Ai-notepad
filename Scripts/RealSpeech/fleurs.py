"""Real Hindi speakers reading sentences aloud. One recording per sentence. Reads only what is on disk.

FLEURS, Google, CC BY 4.0. Read speech from the web, not conversation."""
import hashlib
import io
import tarfile

import numpy as np
from scipy.io import wavfile

from common import DOWNLOADS, save

TUNING, HELD_OUT = 40, 120


def prepare():
    folder, by = DOWNLOADS / "fleurs-hi", {}
    for line in (folder / "test.tsv").read_text().splitlines():
        sentence, file, _, transcript, _, _, gender = line.split("\t")
        by.setdefault(sentence, []).append((file, transcript, gender.lower()))
    order = lambda text: hashlib.sha256(text.encode()).hexdigest()
    chosen = {}
    for index, sentence in enumerate(sorted(by, key=order)[:TUNING + HELD_OUT]):  # an order that knows nothing of the content
        file, transcript, gender = min(by[sentence], key=lambda r: order(r[0]))
        chosen[file] = ("tuning" if index < TUNING else "held-out", transcript, gender)
    rows = []
    with tarfile.open(folder / "test.tar.gz") as tar:
        for member in tar:  # read in memory, nothing is unpacked
            name = member.name.rsplit("/", 1)[-1]
            if member.isfile() and name in chosen:
                rate, data = wavfile.read(io.BytesIO(tar.extractfile(member).read()))
                assert rate == 16000 and data.ndim == 1 and data.dtype.kind == "f", (name, rate, data.dtype)
                kind, transcript, gender = chosen[name]
                rows.append({**save("fleurs-" + name[:-4], np.clip(np.round(data * 32768), -32768, 32767)), "set": kind, "voice": gender, "reference": transcript})
    assert len(rows) == TUNING + HELD_OUT
    return sorted(rows, key=lambda r: r["file"])
