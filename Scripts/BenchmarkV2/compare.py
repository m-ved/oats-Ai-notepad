"""Create a new comparison from verified v2 checkpoints without running inference."""
import argparse
import json
import os
import tempfile
from pathlib import Path

from common import atomic, digest


def compare(run, target):
    ledger = json.loads((run/"ledger.json").read_text())
    if target.exists():
        raise ValueError("Choose a new comparison directory")
    rows = []
    for entry in ledger["entries"]:
        row = {k:entry[k] for k in ("model","fixture","experiment","state")}
        if entry["state"] in {"Completed","Failed"}:
            attempt = entry["attempts"][-1]
            if attempt.get("digest"):
                checkpoint = run/attempt["directory"]/"verified.json"
                if digest(checkpoint) != attempt["digest"]:
                    raise ValueError("Modified checkpoint")
                result = json.loads(checkpoint.read_text())["result"]
                row.update({k:result[k] for k in ("scores","capFrames","targetRecognized","verifiedExposure",
                    "foundMinutes","expectedMinutes","recordedFrames","consumedFrames","drops") if k in result})
        rows.append(row)
    target.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        stage = Path(tmp)/"report"
        stage.mkdir()
        atomic(stage/"comparison.json",{"identity":ledger["identity"],"rows":rows})
        lines=["# Observed benchmark comparison","","Literal WER uses NFC and preserves script. Each row identifies its model and fixture.", "",
               "| Model | Fixture | State | Mic WER | App WER | Verified exposure | Target heard |",
               "|---|---|---|---:|---:|---|---|"]
        for row in rows:
            scores = row.get("scores",{})
            def wer(stream):
                value = scores.get(stream,{}).get("wer")
                return "—" if value is None else f"{value:.2%}"
            lines.append(f"| {row['model']} | {row['fixture']} | {row['state']} | {wer('microphone')} | {wer('application')} | {row.get('verifiedExposure','—')} | {row.get('targetRecognized','—')} |")
        (stage/"comparison.md").write_text("\n".join(lines)+"\n")
        os.rename(stage,target)


if __name__ == "__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("run", type=Path)
    parser.add_argument("destination", type=Path)
    args=parser.parse_args()
    compare(args.run,args.destination)
