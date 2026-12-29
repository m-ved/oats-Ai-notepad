#!/usr/bin/env python3
"""Checks the scorer and fixture timelines against answers worked out by hand.
These say nothing about any diarization model."""
import itertools
import random
import unittest

import fixtures
from score import score


class ScoreTests(unittest.TestCase):
    def check(self, ref, hyp, missed, false, confused, der, collar=0.0):
        r = score(ref, hyp, collar)
        for key, expected in (("missed", missed), ("falseAlarm", false), ("confusion", confused), ("der", der)):
            self.assertAlmostEqual(r[key], expected, places=9, msg=key)
        return r

    def test_labels_are_arbitrary(self):
        self.check([("A", 0, 5), ("B", 5, 10)], [(2, 0, 5), (1, 5, 10)], 0, 0, 0, 0)

    def test_each_error_type(self):
        ref = [("A", 0, 10)]
        self.check(ref, [], 10, 0, 0, 1)
        self.check(ref, [(1, 2, 10)], 2, 0, 0, .2)
        self.check(ref, [(1, 0, 13)], 0, 3, 0, .3)
        self.check([("A", 0, 6), ("B", 6, 10)], [(1, 0, 10)], 0, 0, 4, .4)

    def test_split_speaker_is_confusion(self):
        r = self.check([("A", 0, 10)], [(1, 0, 7), (2, 7, 10)], 0, 0, 3, .3)
        self.assertEqual((r["referenceSpeakers"], r["hypothesisSpeakers"]), (1, 2))

    def test_overlap_counts_every_speaker(self):
        ref = [("A", 0, 6), ("B", 4, 10)]  # 12 s of speech in 10 s
        self.check(ref, [(1, 0, 6), (2, 4, 10)], 0, 0, 0, 0)
        self.check(ref, [(1, 0, 5), (2, 5, 10)], 2, 0, 0, 2 / 12)

    def test_error_can_exceed_one(self):
        self.check([("A", 0, 1)], [(1, 0, 1), (2, 0, 1), (3, 0, 1)], 0, 2, 0, 2)

    def test_matching_is_global_not_greedy(self):
        # Greedy would take A-1 (5 s) and leave B with nothing. The best total is 4 + 4.
        ref = [("A", 0, 9), ("B", 9, 13)]
        hyp = [(1, 0, 5), (2, 5, 9), (1, 9, 13)]
        self.check(ref, hyp, 0, 0, 5, 5 / 13)

    def test_collar_ignores_small_boundary_shifts_only(self):
        ref, hyp = [("A", 0, 5), ("B", 5, 10)], [(1, 0, 5.2), (2, 5.2, 10)]
        self.check(ref, hyp, 0, 0, .2, .02)
        r = self.check(ref, hyp, 0, 0, 0, 0, collar=.25)
        self.assertAlmostEqual(r["referenceSpeech"], 9)

    def test_silence_has_no_rate(self):
        r = score([], [(1, 0, 2)])
        self.assertIsNone(r["der"])
        self.assertAlmostEqual(r["falseAlarm"], 2)

    def test_repeated_and_invalid_turns(self):
        self.check([("A", 0, 4)], [(1, 0, 3), (1, 2, 4)], 0, 0, 0, 0)
        with self.assertRaises(ValueError):
            score([("A", 1, 1)], [])

    def test_matches_brute_force_frames(self):
        """An independent implementation: 10 ms frames and every permutation."""
        rng = random.Random(7)
        for _ in range(40):
            def turns(names):
                return [(rng.choice(names), s := rng.randrange(0, 900), s + rng.randrange(20, 250)) for _ in range(6)]
            ref, hyp = turns("AB"), turns([1, 2, 3])
            frames = [({k for k, s, e in ref if s <= t < e}, {k for k, s, e in hyp if s <= t < e}) for t in range(1200)]
            speech = sum(len(r) for r, _ in frames)
            best = min(
                sum(max(len(r), len(h)) - sum(m.get(x) in h for x in r) for r, h in frames)
                for p in itertools.permutations([1, 2, 3], 2) for m in [dict(zip("AB", p))])
            scale = lambda x: [(k, s / 100, e / 100) for k, s, e in x]
            self.assertAlmostEqual(score(scale(ref), scale(hyp))["der"], best / speech, places=9)


class FixtureTests(unittest.TestCase):
    def test_reference_follows_audible_samples(self):
        rate = fixtures.RATE
        quiet, loud = [0] * (rate // 2), [8000, -8000] * (rate // 2)
        # 0.5 s silence, 1 s voice, 0.5 s silence, 1 s voice, 0.5 s silence
        spans = fixtures.speech_spans(quiet + loud + quiet + loud + quiet)
        self.assertEqual(len(spans), 2)
        for got, want in zip(spans, [(.5, 1.5), (2, 3)]):
            self.assertAlmostEqual(got[0] / rate, want[0], delta=.011)
            self.assertAlmostEqual(got[1] / rate, want[1], delta=.011)

    def test_short_pauses_stay_inside_a_turn(self):
        loud = [8000, -8000] * 4000
        self.assertEqual(len(fixtures.speech_spans(loud + [0] * int(.2 * fixtures.RATE) + loud)), 1)

    def test_mix_places_and_clips(self):
        mixed, turns = fixtures.mix([("A", 10, [30000] * 1600), ("B", 10, [30000] * 1600)], 2000)
        self.assertEqual((len(mixed), max(mixed), mixed[9]), (2000, 32767, 0))
        self.assertEqual([t[0] for t in turns], ["A", "B"])
        self.assertAlmostEqual(turns[0][1], 10 / fixtures.RATE)


if __name__ == "__main__":
    unittest.main()
