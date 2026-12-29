"""Word errors on real speech, where the reference is a human transcript.

Fixed before any result was seen:
- Case, punctuation and apostrophes are ignored, as in Scripts/WindowProbe/score.py.
- Hesitation sounds (HESITATION) are removed from both sides. Whisper leaves them out on purpose.
- Words the speaker broke off are not in the reference. If the model writes one, that is an error.
- English numbers are compared as words, and a few informal spellings are made equal (SAME).
- Speakers are merged in the order their words began. When people talk at once no single order is
  right, so words spoken while only one person talked are also reported apart.
"""
import re
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "WindowProbe"))
import score as base

HESITATION = set("uh um er erm eh ah mm mmm hm hmm mhm huh".split())
SAME = {"kay": ["okay"], "ok": ["okay"], "cause": ["because"], "em": ["them"], "gonna": ["going", "to"], "wanna": ["want", "to"],
        "gotta": ["got", "to"], "kinda": ["kind", "of"], "alright": ["all", "right"],
        "colour": ["color"], "colours": ["colors"], "favourite": ["favorite"], "centre": ["center"], "grey": ["gray"], "programme": ["program"],
        "metre": ["meter"], "metres": ["meters"]}
ONES = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
TENS = "x x twenty thirty forty fifty sixty seventy eighty ninety".split()
ORDINAL = {"one": "first", "two": "second", "three": "third", "five": "fifth", "eight": "eighth", "nine": "ninth", "twelve": "twelfth"}


def number(n):
    if n < 20:
        return [ONES[n]]
    if n < 100:
        return [TENS[n // 10]] + ([ONES[n % 10]] if n % 10 else [])
    if 1100 <= n < 2000 and n % 100 >= 10:
        return number(n // 100) + number(n % 100)  # nineteen ninety five
    for size, name in ((1_000_000, "million"), (1000, "thousand"), (100, "hundred")):
        if n >= size:
            return number(n // size) + [name] + (number(n % size) if n % size else [])


def ordinal(n):
    *head, last = number(n)
    return head + [ORDINAL.get(last) or (last[:-1] + "ieth" if last.endswith("y") else last + "th")]


def spell(match):
    sign, whole, part, tail = match.group(1), int(match.group(2)), match.group(3), match.group(4)
    if whole >= 1_000_000_000:
        return match.group(0)
    if tail in ("st", "nd", "rd", "th"):
        said = ordinal(whole)
    elif part and sign and len(part) == 2:
        said = number(whole) + (number(int(part)) if int(part) else [])  # 12.50 euros: twelve fifty
    else:
        said = number(whole) + (["point"] + [ONES[int(d)] for d in part] if part else [])
    said += {"%": ["percent"], "s": ["s"]}.get(tail, [])
    said += {"€": ["euros"], "$": ["dollars"], "£": ["pounds"]}.get(sign, [])
    return " " + " ".join(said) + " "


def words(text, english=True):
    text = text.lower().translate({0x966 + i: str(i) for i in range(10)})
    text = re.sub(r"(?<=\d),(?=\d)", "", text)
    text = re.sub(r"\b(?:[a-z]\.){2,}", lambda m: m.group(0).replace(".", "") + " ", text)  # l.c.d.
    text = re.sub(r"((?:[a-z]_)+)", lambda m: m.group(0).replace("_", ""), text)  # AMI writes L_C_D_
    if english:
        text = re.sub(r"([€$£]?)(\d+)(?:\.(\d+))?(st|nd|rd|th|%|s)?(?![a-z\d])", spell, text)
        text = text.replace("per cent", "percent")
    return [w for x in base.words(text) if x not in HESITATION for w in (SAME.get(x, [x]) if english else [x])]


def align(reference, heard, same=None):
    """Fewest edits. Gives each reference word its error count: 1 if wrong or missing, plus any words
    added after it. Words added before the first one go to the first. Also totals by kind."""
    n, m = len(reference), len(heard)
    ids = {w: i for i, w in enumerate(dict.fromkeys([*reference, *heard]))}
    r, h = np.array([ids[w] for w in reference], int), np.array([ids[w] for w in heard], int)
    differ = (r[:, None] != h[None, :]).astype(np.int32)
    if same:
        for i, j in same(reference, heard):
            differ[i, j] = 0
    steps = np.arange(m + 1)
    cost = np.empty((n + 1, m + 1), np.int32)
    cost[0] = steps
    for i in range(1, n + 1):
        row = cost[i - 1] + 1
        row[1:] = np.minimum(row[1:], cost[i - 1, :-1] + differ[i - 1])
        cost[i] = np.minimum.accumulate(row - steps) + steps
    marks, i, j = np.zeros(n, int), n, m
    kinds = {"substituted": 0, "deleted": 0, "inserted": 0}
    while i or j:
        if i and j and cost[i, j] == cost[i - 1, j - 1] + differ[i - 1, j - 1]:
            i, j = i - 1, j - 1
            marks[i] += differ[i, j]
            kinds["substituted"] += int(differ[i, j])
        elif i and cost[i, j] == cost[i - 1, j] + 1:
            i -= 1
            marks[i] += 1
            kinds["deleted"] += 1
        else:
            j -= 1
            if n:
                marks[max(i - 1, 0)] += 1
            kinds["inserted"] += 1
    return marks, {"errors": int(cost[n, m]), **kinds, "words": n}


def spread(blocks, seed=1, rounds=4000):
    """95% range of the error rate if the blocks (minutes or sentences) had been drawn again."""
    blocks = np.array([b for b in blocks if b[1]], float)
    if len(blocks) < 5:
        return None
    pick = np.random.default_rng(seed).integers(len(blocks), size=(rounds, len(blocks)))
    sums = blocks[pick].sum(1)
    low, high = np.percentile(100 * sums[:, 0] / sums[:, 1], [2.5, 97.5])
    return [round(float(low), 1), round(float(high), 1)]
