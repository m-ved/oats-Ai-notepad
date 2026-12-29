#!/usr/bin/env python3
"""Known answers for the scoring rules. This says nothing about the model."""
import random
import unittest

import rules
import scripts


class Rules(unittest.TestCase):
    def test_words(self):
        same = lambda a, b: self.assertEqual(rules.words(a), rules.words(b))
        same("the L_C_D_ screen", "The L.C.D. screen.")
        same("the T_V_s are on", "the TVs are on")
        same("uh so um twenty five euros", "So, €25.")
        same("fifty per cent", "50%")
        same("twelve fifty euros", "€12.50")
        same("one point five", "1.5")
        same("nineteen ninety five", "1995")
        same("two thousand four", "2004")
        same("the twenty first of may", "the 21st of May")
        same("the thirtieth", "the 30th")
        same("one hundred thousand", "100,000")
        same("'Kay 'cause it's gonna work", "Okay, because its going to work")
        same("Mm-hmm. Uh-huh.", "")
        self.assertNotEqual(rules.words("yes"), rules.words("yeah"))
        self.assertNotEqual(rules.words("we can"), rules.words("we can't"))
        self.assertEqual(rules.words("२५ लोग, 1,000 घर", english=False), ["25", "लोग", "1000", "घर"])

    def test_alignment(self):
        marks, total = rules.align("we should not go now".split(), "we should go right now".split())
        self.assertEqual((total["errors"], total["words"]), (2, 5))
        self.assertEqual(marks.sum(), 2)
        marks, total = rules.align("a b c".split(), "x a b c".split())
        self.assertEqual((list(marks), total["inserted"]), ([1, 0, 0], 1))
        marks, total = rules.align("a b c".split(), [])
        self.assertEqual((list(marks), total["deleted"]), ([1, 1, 1], 3))
        self.assertEqual(rules.align([], ["x"])[1]["inserted"], 1)

    def test_agrees_with_the_other_scorer(self):
        pick = random.Random(3)
        for _ in range(200):
            a, b = ([pick.choice("abcde") for _ in range(pick.randrange(1, 14))] for _ in range(2))
            marks, total = rules.align(a, b)
            self.assertEqual(total["errors"], rules.base.edits(" ".join(a), " ".join(b))["errors"])
            self.assertEqual(marks.sum(), total["errors"])
            self.assertEqual(total["substituted"] + total["deleted"] + total["inserted"], total["errors"])

    def test_spread_holds_the_rate(self):
        low, high = rules.spread([(1, 10), (0, 10), (3, 10), (1, 10), (2, 10), (0, 10)])
        self.assertLess(low, 11.7)
        self.assertGreater(high, 11.7)
        self.assertIsNone(rules.spread([(1, 10)]))

    def test_same_word_in_either_script(self):
        same = """tutorial ट्यूटोरियल|window विंडो|slide स्लाइड|copy कॉपी|font फॉन्ट|format फॉर्मेट|sample सैंपल|impress इम्प्रेस|file फ़ाइल
            |version वर्जन|system सिस्टम|operating ऑपरेटिंग|click क्लिक|button बटन|project प्रोजेक्ट|meeting मीटिंग|server सर्वर|screen स्क्रीन
            |computer कंप्यूटर|type टाइप|menu मेन्यू|open ओपन|check चेक|user यूज़र|page पेज|option ऑप्शन|feature फीचर|video वीडियो|school स्कूल"""
        for pair in same.split("|"):
            a, b = rules.words(pair, False)
            self.assertEqual(scripts.pairs([a], [b]), [(0, 0)], pair)
            self.assertEqual(scripts.pairs([b], [a]), [(0, 0)], pair)
        for pair in ("slide क्लिक", "open बंद", "file पेज", "slide slides", "फाइल फाइलें", "a आ", "window सिस्टम", "save नहीं", "can नहीं"):
            self.assertEqual(scripts.pairs(*[[w] for w in rules.words(pair, False)]), [], pair)
        a, b = rules.words("यह slide open करें", False), rules.words("यह स्लाइड ओपन करो", False)
        self.assertEqual((rules.align(a, b)[1]["errors"], rules.align(a, b, scripts.pairs)[1]["errors"]), (3, 1))


if __name__ == "__main__":
    unittest.main()
