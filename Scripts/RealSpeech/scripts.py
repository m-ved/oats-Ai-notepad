"""Is a word in English letters the same word as one in Hindi letters? "slide" and "स्लाइड".

The MUCS transcripts write English words in either script, with no rule. This compares consonants
only, so it is a rough second count, never the main one. It applies only across scripts: two words
in the same script must match exactly."""
import itertools
import re

HINDI = {"क": "k", "ख": "k", "ग": "g", "घ": "g", "च": "c", "छ": "c", "ज": "j", "झ": "j", "ट": "t", "ठ": "t", "त": "t", "थ": "t",
         "ड": "d", "ढ": "d", "द": "d", "ध": "d", "न": "n", "ण": "n", "ङ": "n", "ञ": "n", "म": "n", "ं": "n", "ँ": "n", "प": "p", "फ": "f",
         "ब": "b", "भ": "b", "र": "r", "ऋ": "r", "ृ": "r", "ल": "l", "ळ": "l", "व": "v", "श": "s", "ष": "s", "स": "s"}
LATIN = [("ssion", ["sn"]), ("tion", ["sn"]), ("sion", ["jn"]), ("ture", ["cr"]), ("sch", ["sk"]), ("tch", ["c"]), ("ch", ["c", "k"]), ("ck", ["k"]),
         ("ph", ["f"]), ("sh", ["s"]), ("th", ["t", "d"]), ("gh", ["", "g"]), ("dg", ["j"]), ("qu", ["kv", "k"]), ("x", ["ks"]), ("q", ["k"]),
         ("s", ["s", "j"]), ("z", ["j"]), ("m", ["n"]), ("w", ["v", ""])]


def squeeze(text):
    return re.sub(r"(.)\1+", r"\1", text)


def hindi(word):
    first = {"य": "y", "ह": "h"}.get(word[0], "")
    return {squeeze(first + "".join(HINDI.get(c, "") for c in word))}


def latin(word):
    word = re.sub(r"^wr", "r", re.sub(r"^kn", "n", word))
    pieces, i = [], 0
    while i < len(word):
        for text, options in LATIN:
            if word.startswith(text, i):
                pieces.append(options)
                i += len(text)
                break
        else:
            c, after = word[i], word[i + 1:i + 2]
            pieces.append(["", "y"] if c == "u" and i == 0 else ["s"] if c == "c" and after in tuple("eiy") else ["k"] if c == "c" else ["g", "j"] if c == "g" and after in tuple("eiy")
                          else [c] if c in "bdfgjklnprtv" or c in "yh" and i == 0 else [""])
            i += 1
    return {squeeze("".join(p)) for p in itertools.islice(itertools.product(*pieces), 256)}


def kind(word):
    return "hi" if re.search("[\u0900-\u097f]", word) else "en" if re.fullmatch("[a-z]+", word) else None


def pairs(reference, heard):
    """Positions where the two words differ only in script."""
    keys = {w: (hindi if kind(w) == "hi" else latin)(w) - {""} for w in {*reference, *heard} if kind(w)}
    at = {}
    for j, w in enumerate(heard):
        for key in keys.get(w, ()):
            at.setdefault((kind(w), key), []).append(j)
    return [(i, j) for i, w in enumerate(reference) for key in keys.get(w, ()) for j in at.get(({"hi": "en", "en": "hi"}[kind(w)], key), ())]
