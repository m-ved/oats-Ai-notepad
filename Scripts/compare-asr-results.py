#!/usr/bin/env python3
"""Score Phase 0B.1.1 baseline reports. Does not invent missing metrics."""
from __future__ import annotations

import argparse
import json
import math
import re
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


NUMBER_WORDS = {
    "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5",
    "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10",
    "eleven": "11", "twelve": "12", "thirteen": "13", "fourteen": "14", "fifteen": "15",
    "sixteen": "16", "seventeen": "17", "eighteen": "18", "nineteen": "19", "twenty": "20",
    "thirty": "30", "forty": "40", "fifty": "50", "sixty": "60", "seventy": "70",
    "eighty": "80", "ninety": "90", "hundred": "100", "thousand": "1000",
    "twentieth": "20", "twenty-sixth": "26", "sixth": "6",
}


def normalize(text: str) -> str:
    """Lowercase and keep letters, numbers, and combining marks.

    Devanagari vowel signs are combining marks. Dropping them would split
    Hindi words and inflate WER, so they are retained.
    """
    text = text.lower()
    chars = []
    for ch in text:
        category = unicodedata.category(ch)
        if category[0] in {"L", "N", "M"} or ch.isspace():
            chars.append(ch)
        else:
            chars.append(" ")
    return " ".join("".join(chars).split())


def normalize_equivalent(text: str) -> str:
    """Normalize punctuation and common spoken/written number equivalents.

    This is reported separately from raw WER. It does not treat Hindi
    transliteration as identical to Devanagari.
    """
    text = text.lower().replace("$", " ").replace("%", " percent ")
    text = text.replace("@", " at ").replace(".", " ")
    tokens = []
    for raw in re.findall(r"[\w]+", text, flags=re.UNICODE):
        tokens.append(NUMBER_WORDS.get(raw, raw))
    # Collapse digit sequences such as 4 2 0 0 0 already handled per token.
    joined = " ".join(tokens)
    joined = joined.replace("42 1000", "42000").replace("forty two thousand", "42000")
    return joined


def tokenize(text: str) -> list[str]:
    n = normalize(text)
    return n.split() if n else []


def levenshtein_ops(ref: list[str], hyp: list[str]) -> tuple[int, int, int, int]:
    n, m = len(ref), len(hyp)
    dp = [[0] * (m + 1) for _ in range(n + 1)]
    bt = [[None] * (m + 1) for _ in range(n + 1)]
    for i in range(1, n + 1):
        dp[i][0] = i
        bt[i][0] = "del"
    for j in range(1, m + 1):
        dp[0][j] = j
        bt[0][j] = "ins"
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            if ref[i - 1] == hyp[j - 1]:
                dp[i][j] = dp[i - 1][j - 1]
                bt[i][j] = "eq"
            else:
                choices = [
                    (dp[i - 1][j] + 1, "del"),
                    (dp[i][j - 1] + 1, "ins"),
                    (dp[i - 1][j - 1] + 1, "sub"),
                ]
                dp[i][j], bt[i][j] = min(choices, key=lambda x: x[0])
    i, j = n, m
    ins = dele = sub = 0
    while i > 0 or j > 0:
        op = bt[i][j]
        if op == "eq":
            i -= 1
            j -= 1
        elif op == "sub":
            sub += 1
            i -= 1
            j -= 1
        elif op == "del":
            dele += 1
            i -= 1
        else:
            ins += 1
            j -= 1
    return dp[n][m], ins, dele, sub


def wer_bundle(reference: str, hypothesis: str) -> dict:
    ref, hyp = tokenize(reference), tokenize(hypothesis)
    if not ref:
        return {"wer": None, "insertions": None, "deletions": None, "substitutions": None,
                "insertionRate": None, "deletionRate": None, "substitutionRate": None}
    dist, ins, dele, sub = levenshtein_ops(ref, hyp)
    n = len(ref)
    return {
        "wer": dist / n,
        "insertions": ins,
        "deletions": dele,
        "substitutions": sub,
        "insertionRate": ins / n,
        "deletionRate": dele / n,
        "substitutionRate": sub / n,
    }


def cer(reference: str, hypothesis: str) -> float | None:
    ref = list(normalize(reference).replace(" ", ""))
    hyp = list(normalize(hypothesis).replace(" ", ""))
    if not ref:
        return None
    dist, *_ = levenshtein_ops(ref, hyp)
    return dist / len(ref)


def contains_word(hypothesis: str, word: str) -> bool:
    return normalize(word) in normalize(hypothesis)


def split_word(hypothesis: str, word: str) -> bool:
    tokens = tokenize(word)
    if len(tokens) == 1 and len(tokens[0]) >= 8:
        stem = tokens[0]
        hyp = normalize(hypothesis)
        if stem in hyp:
            return False
        # Detect a mid-word split such as "micro architecture" for Microarchitecture.
        for i in range(3, len(stem) - 2):
            if stem[:i] in hyp.split() and stem[i:] in hyp.split():
                return True
    return False


def mean(values: list[float]) -> float | None:
    return sum(values) / len(values) if values else None


def load_report(path: Path) -> dict | None:
    if not path.exists():
        return None
    return json.loads(path.read_text())


def score_model(report: dict, manifest: dict) -> dict:
    fixtures = {f["id"]: f for f in manifest["fixtures"]}
    rows = []
    for row in report.get("fixtures", []):
        meta = fixtures.get(row["id"], {})
        ref = meta.get("referenceTranscript") or row.get("reference") or ""
        if row.get("experiment") in {"D", "E1"}:
            ref = " ".join(part for part in [meta.get("referenceTranscript"), meta.get("applicationReferenceTranscript")] if part)
        if row.get("experiment") == "I":
            # Endurance audio may truncate the last loop. Marker coverage is the primary I accuracy check.
            ref = meta.get("referenceTranscript") or row.get("reference") or ""
        hyp = row.get("hypothesis") or ""
        scored = dict(row)
        # Endurance references can include a truncated final loop, and 30/60 min
        # Levenshtein matrices are unnecessary for the coverage/resource questions.
        score_accuracy = bool(ref) and row.get("experiment") != "I"
        scored.update(wer_bundle(ref, hyp) if score_accuracy else {
            "wer": None, "insertions": None, "deletions": None, "substitutions": None,
            "insertionRate": None, "deletionRate": None, "substitutionRate": None,
        })
        scored["cer"] = cer(ref, hyp) if score_accuracy else None
        if score_accuracy:
            raw_tokens_ref = tokenize(ref)
            eq_ref = normalize_equivalent(ref)
            eq_hyp = normalize_equivalent(hyp)
            scored["normalizedEquivalentWER"] = wer_bundle(eq_ref, eq_hyp).get("wer")
            scored["rawUnnormalizedWER"] = scored["wer"]
        else:
            scored["normalizedEquivalentWER"] = None
            scored["rawUnnormalizedWER"] = None
        if row.get("experiment") == "B" and row.get("targetWord"):
            scored["targetPresent"] = contains_word(hyp, row["targetWord"])
            scored["targetSplit"] = split_word(hyp, row["targetWord"])
        if row.get("experiment") == "C":
            scored["repetitionPreserved"] = repetition_preserved(ref, hyp)
        if row.get("experiment") == "I":
            hyp_n = normalize(hyp)
            markers = re.findall(r"timestamp check at minute (\d+)", normalize(ref))
            spoken = {
                "0": "zero", "1": "one", "2": "two", "3": "three", "4": "four", "5": "five",
                "6": "six", "7": "seven", "8": "eight", "9": "nine", "10": "ten",
                "11": "eleven", "12": "twelve", "13": "thirteen", "14": "fourteen", "15": "fifteen",
                "16": "sixteen", "17": "seventeen", "18": "eighteen", "19": "nineteen", "20": "twenty",
                "30": "thirty", "40": "forty", "50": "fifty", "60": "sixty",
            }
            found = []
            for m in markers:
                aliases = {m, spoken.get(m, m)}
                if any(f"minute {alias}" in hyp_n for alias in aliases):
                    found.append(m)
            scored["markerCount"] = len(markers)
            scored["markersFound"] = len(found)
            scored["markerCoverage"] = (len(found) / len(markers)) if markers else None
        if row.get("experiment") == "F" and not (meta.get("referenceTranscript") or "").strip():
            words = tokenize(hyp)
            scored["hallucinatedWords"] = len(words)
            scored["hallucination"] = len(words) > 0
        if row.get("experiment") == "E1":
            mic_ref = meta.get("referenceTranscript") or ""
            app_ref = meta.get("applicationReferenceTranscript") or ""
            scored["micWER"] = wer_bundle(mic_ref, row.get("microphoneHypothesis") or "").get("wer")
            scored["appWER"] = wer_bundle(app_ref, row.get("applicationHypothesis") or "").get("wer")
            scored["crossChannelContamination"] = contamination(
                row.get("microphoneHypothesis") or "", row.get("applicationHypothesis") or "", mic_ref, app_ref
            )
        rows.append(scored)
    return {"modelID": report.get("modelID"), "loadSeconds": report.get("loadSeconds"),
            "paced": report.get("paced"), "complete": report.get("complete"), "rows": rows}


def repetition_preserved(reference: str, hypothesis: str) -> bool | None:
    ref = tokenize(reference)
    hyp = tokenize(hypothesis)
    if not ref:
        return None
    needed = {}
    for i in range(1, len(ref)):
        if ref[i] == ref[i - 1]:
            needed[ref[i]] = needed.get(ref[i], 1) + 1
    if "very" in ref:
        needed["very"] = max(needed.get("very", 0), ref.count("very"))
    if not needed:
        # Phrase-level repeats such as "Friday, Friday" or "test the test"
        for token in set(ref):
            if ref.count(token) >= 2:
                needed[token] = ref.count(token)
    if not needed:
        return None
    return all(hyp.count(token) >= count for token, count in needed.items())


def extra_repeats(reference: str, hypothesis: str) -> float | None:
    ref = tokenize(reference)
    hyp = tokenize(hypothesis)
    if not ref:
        return None
    extra = 0
    for i in range(1, len(hyp)):
        if hyp[i] == hyp[i - 1] and ref.count(hyp[i]) < hyp.count(hyp[i]):
            extra += 1
    return extra / len(ref)


def contamination(mic_hyp: str, app_hyp: str, mic_ref: str, app_ref: str) -> dict:
    mic_tokens = set(tokenize(mic_hyp))
    app_tokens = set(tokenize(app_hyp))
    mic_only = set(tokenize(mic_ref)) - set(tokenize(app_ref))
    app_only = set(tokenize(app_ref)) - set(tokenize(mic_ref))
    leaked_to_app = sorted(mic_only & app_tokens)
    leaked_to_mic = sorted(app_only & mic_tokens)
    return {
        "micWordsInApplication": leaked_to_app,
        "applicationWordsInMicrophone": leaked_to_mic,
        "contaminated": bool(leaked_to_app or leaked_to_mic),
    }


def summarize(scored: dict) -> dict:
    rows = scored["rows"]
    def exp(name): return [r for r in rows if r.get("experiment") == name]
    boundary = [r for r in exp("B") if r.get("role") == "boundary"]
    control = [r for r in exp("B") if r.get("role") == "control"]
    silence = [r for r in exp("F") if r.get("hallucination") is not None]
    return {
        "modelID": scored["modelID"],
        "loadSeconds": scored["loadSeconds"],
        "englishWER": mean([r["wer"] for r in rows if r.get("id", "").startswith("A-") and r.get("wer") is not None and not (r.get("transcriptionDrops") or 0)]),
        "englishWERAcceleratedWithDrops": mean([r["wer"] for r in rows if r.get("id", "").startswith("A-") and r.get("paced") is False and (r.get("transcriptionDrops") or 0) > 0]),
        "acceleratedADropFixtures": sum(1 for r in rows if r.get("id", "").startswith("A-") and (r.get("transcriptionDrops") or 0) > 0),
        "indianEnglishWER": next((r["wer"] for r in rows if r.get("id") == "G-en-in"), None),
        "hindiWER": next((r["wer"] for r in rows if r.get("id") == "G-hi"), None),
        "hinglishWER": next((r["wer"] for r in rows if r.get("id") == "G-hinglish"), None),
        "boundaryAccuracy": mean([1.0 if r.get("targetPresent") else 0.0 for r in boundary]) if boundary else None,
        "controlAccuracy": mean([1.0 if r.get("targetPresent") else 0.0 for r in control]) if control else None,
        "firstPartialSeconds": mean([r["firstPartialSeconds"] for r in rows if r.get("paced") and r.get("experiment") == "A" and isinstance(r.get("firstPartialSeconds"), (int, float))]),
        "firstPartialSecondsAccelerated": mean([r["firstPartialSeconds"] for r in rows if not r.get("paced") and r.get("experiment") not in {"I", "F"} and isinstance(r.get("firstPartialSeconds"), (int, float))]),
        "finalizationSeconds": mean([r["finishFlushSeconds"] for r in rows if r.get("paced") and r.get("experiment") == "A" and isinstance(r.get("finishFlushSeconds"), (int, float))]),
        "acceleratedFinishFlushSeconds": mean([r["finishFlushSeconds"] for r in rows if not r.get("paced") and r.get("experiment") not in {"I", "F"} and isinstance(r.get("finishFlushSeconds"), (int, float))]),
        "averageCPU": mean([r.get("resources", {}).get("cpuMeanPct") for r in rows if r.get("paced") and r.get("experiment") in {"A", "I"} and r.get("resources", {}).get("cpuMeanPct") is not None]),
        "averageCPUAccelerated": mean([r.get("resources", {}).get("cpuMeanPct") for r in rows if not r.get("paced") and r.get("experiment") not in {"I"} and (r.get("resources") or {}).get("sampleCount", 0) >= 2 and r.get("resources", {}).get("cpuMeanPct") is not None]),
        "peakMemoryMB": max((r.get("resources", {}).get("footprintSamplePeakMB") or 0) for r in rows) if rows else None,
        "realTimeFactor": mean([r["realTimeFactor"] for r in rows if r.get("paced") and r.get("experiment") in {"A", "I"} and isinstance(r.get("realTimeFactor"), (int, float))]),
        "realTimeFactorAccelerated": mean([r["realTimeFactor"] for r in rows if not r.get("paced") and r.get("experiment") not in {"I", "F"} and isinstance(r.get("realTimeFactor"), (int, float))]),
        "hallucinationFixtures": (sum(1 for r in silence if r.get("hallucination")) if silence else None),
        "missingWordRate": mean([r["deletionRate"] for r in rows if r.get("deletionRate") is not None]),
        "repeatedWordRate": mean([extra_repeats(r.get("reference") or "", r.get("hypothesis") or "") for r in rows if r.get("reference")]),
        "technicalWER": mean([r["wer"] for r in exp("J") if r.get("wer") is not None]),
        "technicalEquivalentWER": mean([r["normalizedEquivalentWER"] for r in exp("J") if r.get("normalizedEquivalentWER") is not None]),
        "hindiCER": next((r["cer"] for r in rows if r.get("id") == "G-hi"), None),
        "hinglishCER": next((r["cer"] for r in rows if r.get("id") == "G-hinglish"), None),
        "finishFlushSeconds": mean([r["finishFlushSeconds"] for r in rows if isinstance(r.get("finishFlushSeconds"), (int, float))]),
        "enduranceMarkerCoverage": mean([r["markerCoverage"] for r in exp("I") if r.get("markerCoverage") is not None]),
        "crossChannelContamination": any((r.get("crossChannelContamination") or {}).get("contaminated") for r in exp("E1")),
        "repetitionPreservedRate": mean([1.0 if r.get("repetitionPreserved") else 0.0 for r in exp("C") if r.get("repetitionPreserved") is not None]),
    }


def fmt(value) -> str:
    if value is None:
        return "NOT MEASURED"
    if isinstance(value, bool):
        return "yes" if value else "no"
    if isinstance(value, float):
        return f"{value:.3f}"
    return str(value)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=str(ROOT / "Benchmarks"))
    args = parser.parse_args()
    root = Path(args.root)
    manifest = json.loads((root / "Manifests/suite.json").read_text())
    models = [
        "openai_whisper-small",
        "openai_whisper-large-v3-v20240930_turbo_632MB",
    ]
    summaries = {}
    scored_all = {}
    for model in models:
        report = load_report(root / "Reports" / f"{model}.json")
        paced = load_report(root / "Reports" / f"{model}-paced.json")
        if paced and report:
            paced_ids = {row["id"] for row in paced.get("fixtures", [])}
            kept = [row for row in report.get("fixtures", []) if row.get("id") not in paced_ids]
            report = dict(report)
            report["fixtures"] = kept + paced.get("fixtures", [])
            report["pacedOverlay"] = sorted(paced_ids)
        elif paced and not report:
            report = paced
        if not report:
            summaries[model] = None
            continue
        scored = score_model(report, manifest)
        scored_all[model] = scored
        summaries[model] = summarize(scored)
        (root / "Reports" / f"{model}-scored.json").write_text(json.dumps(scored, indent=2, ensure_ascii=False) + "\n")
    comparison = {"summaries": summaries}
    (root / "Reports" / "comparison.json").write_text(json.dumps(comparison, indent=2) + "\n")

    small = summaries.get(models[0]) or {}
    turbo = summaries.get(models[1]) or {}
    lines = [
        "| Metric | Small | Turbo |",
        "| --- | ---: | ---: |",
    ]
    keys = [
        ("English WER", "englishWER"),
        ("Indian English WER", "indianEnglishWER"),
        ("Hindi WER", "hindiWER"),
        ("Hinglish WER", "hinglishWER"),
        ("Boundary accuracy", "boundaryAccuracy"),
        ("First partial latency", "firstPartialSeconds"),
        ("Paced finish flush latency", "finalizationSeconds"),
        ("Accelerated finish flush latency", "acceleratedFinishFlushSeconds"),
        ("Average CPU", "averageCPU"),
        ("Peak memory", "peakMemoryMB"),
        ("Real-time factor", "realTimeFactor"),
        ("Hallucinations", "hallucinationFixtures"),
        ("Missing words", "missingWordRate"),
        ("Repeated words", "repeatedWordRate"),
        ("Technical WER", "technicalWER"),
        ("Technical equivalent WER", "technicalEquivalentWER"),
        ("Hindi CER", "hindiCER"),
        ("Hinglish CER", "hinglishCER"),
        ("Finish flush latency", "finishFlushSeconds"),
        ("Endurance marker coverage", "enduranceMarkerCoverage"),
        ("Cross-channel contamination", "crossChannelContamination"),
    ]
    for label, key in keys:
        lines.append(f"| {label} | {fmt(small.get(key) if small else None)} | {fmt(turbo.get(key) if turbo else None)} |")
    (root / "Reports" / "comparison.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
