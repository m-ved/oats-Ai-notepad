#!/usr/bin/env python3
"""Diarization error rate, computed exactly on interval boundaries (no frame rounding).

Rules, declared once and applied to every result:
  * Overlapping speech is scored. Two people talking for 1 s is 2 s of reference speech.
  * Speakers are matched one to one by the assignment that maximizes shared time.
  * The primary figure uses no collar. A second figure removes 0.25 s either side of
    every reference boundary, the older NIST convention.
  * DER = (missed + false alarm + confusion) / reference speech. It is undefined when the
    reference has no speech, where the false alarm seconds are reported instead.
"""
from functools import lru_cache


def _merge(turns):
    """Union each speaker's own turns, so a duplicated turn can't count twice."""
    by = {}
    for speaker, start, end in turns:
        if not end > start:
            raise ValueError(f"empty or invalid turn: {speaker} {start} {end}")
        by.setdefault(speaker, []).append((start, end))
    out = []
    for speaker, spans in by.items():
        spans.sort()
        current = list(spans[0])
        for start, end in spans[1:]:
            if start <= current[1]:
                current[1] = max(current[1], end)
            else:
                out.append((speaker, *current))
                current = [start, end]
        out.append((speaker, *current))
    return out


def _match(weights, refs, hyps):
    """Best one-to-one assignment, exact for the speaker counts in this suite."""
    if min(len(refs), len(hyps)) > 14:
        raise ValueError("too many speakers for exact matching")
    if len(refs) > len(hyps):
        flipped = _match({(h, r): w for (r, h), w in weights.items()}, hyps, refs)
        return {r: h for h, r in flipped.items()}

    # Iterate the larger side, keep a bitmask over the smaller one.
    @lru_cache(None)
    def best(index, used):
        if index == len(hyps):
            return 0.0, ()
        top = best(index + 1, used)
        for bit, ref in enumerate(refs):
            weight = weights.get((ref, hyps[index]), 0)
            if weight > 0 and not used >> bit & 1:
                score, pairs = best(index + 1, used | 1 << bit)
                if score + weight > top[0]:
                    top = score + weight, pairs + ((ref, hyps[index]),)
        return top

    return dict(best(0, 0)[1])


def score(reference, hypothesis, collar=0.0):
    reference, hypothesis = _merge(reference), _merge(hypothesis)
    skipped = [(t - collar, t + collar) for _, s, e in reference for t in (s, e)] if collar else []
    points = sorted({t for _, s, e in reference + hypothesis for t in (s, e)} | {t for z in skipped for t in z})
    pieces = []
    for start, end in zip(points, points[1:]):
        middle = (start + end) / 2
        if any(a < middle < b for a, b in skipped):
            continue
        ref = {k for k, s, e in reference if s < middle < e}
        hyp = {k for k, s, e in hypothesis if s < middle < e}
        if ref or hyp:
            pieces.append((end - start, ref, hyp))
    weights = {}
    for length, ref, hyp in pieces:
        for r in ref:
            for h in hyp:
                weights[r, h] = weights.get((r, h), 0) + length
    mapping = _match(weights, sorted({k for k, *_ in reference}), sorted({k for k, *_ in hypothesis}))
    missed = false = confused = speech = 0.0
    for length, ref, hyp in pieces:
        correct = sum(mapping.get(r) in hyp for r in ref)
        speech += length * len(ref)
        missed += length * max(0, len(ref) - len(hyp))
        false += length * max(0, len(hyp) - len(ref))
        confused += length * (min(len(ref), len(hyp)) - correct)
    return {
        "referenceSpeech": speech, "missed": missed, "falseAlarm": false, "confusion": confused,
        "der": (missed + false + confused) / speech if speech else None,
        "referenceSpeakers": len({k for k, *_ in reference}), "hypothesisSpeakers": len({k for k, *_ in hypothesis}),
        "mapping": mapping,
    }
