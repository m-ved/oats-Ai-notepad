#!/usr/bin/env python3
"""Known answers for the scoring rules. This says nothing about the model."""
import json
import re
import unittest

import score


class Scoring(unittest.TestCase):
    def check(self, reference, hypothesis, *expected):
        r = score.edits(reference, hypothesis)
        self.assertEqual((r["substituted"], r["deleted"], r["inserted"], r["words"]), expected)

    def test_counts(self):
        self.check("the plan is good", "The plan is good.", 0, 0, 0, 4)
        self.check("the plan is good", "the plan is not good", 0, 0, 1, 4)
        self.check("the plan is good", "a plan good", 1, 1, 0, 4)
        self.check("the plan is good", "", 0, 4, 0, 4)
        self.check("", "thank you", 0, 0, 2, 0)
        self.check("don't", "dont", 0, 0, 0, 1)

    def test_devanagari_words_stay_whole(self):
        self.assertEqual(score.words("मैं कल मीटिंग में हूँ।"), ["मैं", "कल", "मीटिंग", "में", "हूं"])
        self.check("ज़रूरी काम", "जरूरी काम", 0, 0, 0, 2)
        self.check("यह सही नहीं है", "यह सही है", 0, 1, 0, 4)

    def test_alternatives(self):
        self.check("we need {twenty five|25} people", "we need 25 people", 0, 0, 0, 5)
        self.check("we need {twenty five|25} people", "we need twenty five people", 0, 0, 0, 5)
        self.check("we need {twenty five|25} people", "we need 26 people", 1, 0, 0, 5)
        self.check("कल {meeting|मीटिंग} है", "कल मीटिंग है", 0, 0, 0, 3)
        self.assertEqual(score.spoken("कल {meeting|मीटिंग} है"), "कल meeting है")

    def test_matches_the_earlier_scorer_on_english(self):
        """The rules must reproduce the independent rescoring: 16 of 1,000 and 108 of 681."""
        from texts import SEEN
        from build import OUT
        path = OUT / "evidence-superseded/report-0437-before-windowClipTime.json"
        if not path.exists():
            self.skipTest("the superseded report is only on the development machine")
        report = json.loads(path.read_text())
        known, agreement = [], []
        for name, row in report["current"].items():
            if name.startswith("script"):
                known.append(score.edits(SEEN, row["text"]))
            else:
                agreement.append(score.edits(re.sub(r"[{}|]", " ", report["whole"][name]["text"]), row["text"]))
        self.assertEqual((score.add(known)["errors"], score.add(known)["words"]), (16, 1000))
        self.assertEqual((score.add(agreement)["errors"], score.add(agreement)["words"]), (108, 681))

    def test_quantiles_are_measured_values(self):
        values = [3, 1, 2, 10]
        self.assertEqual([score.quantile(values, q) for q in (0.5, 0.95, 1)], [2, 10, 10])
        self.assertIsNone(score.quantile([], 0.5))


if __name__ == "__main__":
    unittest.main()
