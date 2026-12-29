"""Word errors against a known script, and agreement between two decoder outputs.

The same edit count serves both, but only the first is a word error rate. Callers must say which.

Rules: case and punctuation are ignored and apostrophes dropped, as in the earlier report. Vowel
signs stay part of a Devanagari word. Chandrabindu counts as anusvara and nukta is ignored, both
common spelling differences. A reference may give accepted spellings in braces, "{25|twenty five}".
The first one is what the voice reads and what counts towards the length.
"""
import math
import re
import unicodedata


def words(text):
    text = unicodedata.normalize("NFD", text.lower()).replace("\u093c", "").replace("\u0901", "\u0902")
    out = []
    for c in unicodedata.normalize("NFC", text):
        if c in "'’":
            continue
        out.append(c if unicodedata.category(c)[0] in "LNM" or c == "_" else " ")
    return "".join(out).split()


def parts(reference):
    """The reference as a list of alternatives, each a list of words."""
    result = []
    for piece in re.split(r"(\{[^}]*\})", reference):
        if piece.startswith("{"):
            result.append([words(option) for option in piece[1:-1].split("|")])
        else:
            result += [[[w]] for w in words(piece)]
    return result


def spoken(reference):
    return re.sub(r"\{([^|}]*)[^}]*\}", r"\1", reference)


def edits(reference, hypothesis):
    """Fewest edits as substitutions, deletions and insertions, plus the reference length."""
    hyp = words(hypothesis)
    row = [(j, 0, 0, j) for j in range(len(hyp) + 1)]  # total, substituted, deleted, inserted
    length = 0
    for options in parts(reference):
        length += len(options[0])
        ends = []
        for option in options:
            current = row
            for word in option:
                following = [(current[0][0] + 1, current[0][1], current[0][2] + 1, current[0][3])]
                for j, heard in enumerate(hyp, 1):
                    a, b, c = current[j - 1], current[j], following[j - 1]
                    same = word == heard
                    following.append(min((a[0] + (not same), a[1] + (not same), a[2], a[3]),
                                         (b[0] + 1, b[1], b[2] + 1, b[3]), (c[0] + 1, c[1], c[2], c[3] + 1)))
                current = following
            ends.append(current)
        row = [min(choices) for choices in zip(*ends)]
    total, substituted, deleted, inserted = row[-1]
    return {"errors": total, "substituted": substituted, "deleted": deleted, "inserted": inserted, "words": length}


def add(rows):
    return {k: sum(r[k] for r in rows) for k in ("errors", "substituted", "deleted", "inserted", "words")}


def percent(row):
    return 100 * row["errors"] / row["words"] if row["words"] else None


def quantile(values, q):
    """Nearest rank, so every reported figure is one that was measured."""
    values = sorted(values)
    return values[max(0, math.ceil(len(values) * q) - 1)] if values else None
