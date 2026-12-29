#!/usr/bin/env python3
"""Fetches the pinned SpeakerKit models into LocalModels/SpeakerKit. Developer use only.

Without --download it lists the files and contacts nothing. The app never runs this."""
import hashlib
import platform
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / "Sources/Speakers/LocalSpeakerModels.swift").read_text()
REVISION = re.search(r'revision = "([0-9a-f]{40})"', SOURCE)[1]
VARIANT = "W8A16" if int(platform.mac_ver()[0].split(".")[0]) >= 15 else "W32A32"
FILES = [(p, int(n), kind, digest) for p, n, kind, digest in
         re.findall(r'\.init\("([^"]+)", (\d+), \.(sha256|gitBlob)\("([0-9a-f]+)"\)\)', SOURCE)
         if not p.startswith("speaker_segmenter/") or f"/{VARIANT}/" in p]


def valid(data, size, kind, digest):
    if kind == "sha256":
        found = hashlib.sha256(data).hexdigest()
    else:
        found = hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
    return len(data) == size and found == digest


def main():
    target = ROOT / "LocalModels/SpeakerKit"
    print(f"argmaxinc/speakerkit-coreml at {REVISION}\n{len(FILES)} files, {sum(f[1] for f in FILES) / 1e6:.1f} MB, to {target}")
    if sys.argv[1:] != ["--download"]:
        for path, size, *_ in FILES:
            print(f"{size:>9}  {path}")
        print("Nothing downloaded. Pass --download to fetch these files from huggingface.co.")
        return
    for path, size, kind, digest in FILES:
        out = target / path
        if out.exists() and valid(out.read_bytes(), size, kind, digest):
            continue
        request = urllib.request.Request(f"https://huggingface.co/argmaxinc/speakerkit-coreml/resolve/{REVISION}/{path}",
                                         headers={"User-Agent": "model-fetch"})
        with urllib.request.urlopen(request, timeout=60) as response:
            data = response.read(size + 1)
        if not valid(data, size, kind, digest):
            sys.exit(f"Rejected {path}: content differs from the pinned version")
        out.parent.mkdir(parents=True, exist_ok=True)
        partial = out.with_name(out.name + ".partial")
        partial.write_bytes(data)
        partial.replace(out)
        print("ok", path)
    print("All files verified.")


if __name__ == "__main__":
    main()
