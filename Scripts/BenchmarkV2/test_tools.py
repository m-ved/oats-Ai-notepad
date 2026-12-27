import json
import random
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from common import RATE, atomic, distance, marker_hits, phrase, score, tokens
from prepare import write_wav, sentence_assets
from run import SMALL, eligible_seconds, evaluate, run


class MeasurementTests(unittest.TestCase):
    def test_edit_distance_and_unicode(self):
        rng = random.Random(2)
        for _ in range(90):
            a, b = ([rng.randrange(5) for _ in range(rng.randrange(20))] for _ in range(2))
            previous = list(range(len(b)+1))
            for i,x in enumerate(a):
                cur = [i+1]
                for j,y in enumerate(b):
                    cur.append(min(cur[-1]+1,previous[j+1]+1,previous[j]+(x!=y)))
                previous = cur
            self.assertEqual(previous[-1],distance(a,b))
        self.assertEqual(tokens("हिन्दी, meeting"), ["हिन्दी", "meeting"])
        self.assertEqual(score("é", "e\u0301")["wer"],0)
        self.assertGreater(score("कल","kal")["wer"],0)

    def test_planned_duration_caps_short_tracks_and_excludes_pause(self):
        f = dict(tracks={"microphone":{"frames":16000},"application":{"frames":32000}},
                 stopFrame=28000, pauses=[{"start":8000, "end":12000}])
        self.assertEqual(eligible_seconds(f),1.5)

    def test_whole_words_and_one_to_one_timed_markers(self):
        self.assertFalse(phrase("microarchitectures","microarchitecture"))
        self.assertTrue(phrase("AI: artificial intelligence","artificial intelligence"))
        segments=[{"start":18,"end":22,"text":"Time stamp check at minute twenty one."}]
        markers=[{"minute":1,"frame":20*RATE},{"minute":20,"frame":20*RATE},
                 {"minute":21,"frame":20*RATE},{"minute":21,"frame":20*RATE}]
        self.assertEqual(marker_hits(segments,markers),[21])
        self.assertEqual(marker_hits(segments,[{"minute":21,"frame":120*RATE}]),[])

    def test_reject_stale_reference_even_with_valid_wav(self):
        import hashlib
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/"work").mkdir()
            clip = bytes([1, 0])*100
            for sentence in ("First.", "Second."):
                prefix = hashlib.sha256(sentence.encode()).hexdigest()[:12]
                write_wav(root/"work"/f"sent-{prefix}.wav", clip)
            self.assertEqual(len(sentence_assets(root, "First.", clip+bytes(20))), 1)
            with self.assertRaisesRegex(ValueError, "source body PCM"):
                sentence_assets(root, "First. Second.", clip+bytes(20))

    def test_boundary_requires_actual_cut(self):
        f=dict(experiment="B",interval=[90000,102000],role="boundary",target="test",refs={})
        row=dict(segments=[],capFrames={},valid=True)
        self.assertFalse(evaluate(row.copy(),f)["valid"])
        row["capFrames"]={"microphone":[96000]}
        self.assertTrue(evaluate(row.copy(),f)["valid"])
        f["role"]="control"
        self.assertFalse(evaluate(row.copy(),f)["valid"])

    def test_resume_validates_completed_row_and_rejects_changed_input(self):
        from common import digest
        with tempfile.TemporaryDirectory() as tmp:
            base=Path(tmp).resolve()
            d=base/"suite"; d.mkdir()
            wav=d/"a.wav"; write_wav(wav,bytes(800))
            atomic(d/"suite.json",dict(version=2, fixtures=[dict(id="a",experiment="F",refs={"microphone":""},
                tracks={"microphone":dict(file="a.wav",frames=400,sha256=digest(wav))})]))
            models=base/"models"
            for path in [models/SMALL,models/"tokenizers"/"whisper-small"]: path.mkdir(parents=True)
            binary=base/"probe"; binary.touch()
            args=SimpleNamespace(suite=d,run=base/"run",models=models,binary=binary,experiments=None,
                                 model=[SMALL],burst=False,retry=False)
            def execute(cmd,**kwargs):
                if cmd[0]==binary:
                    atomic(cmd[1]/"result.json",dict(valid=True,segments=[]))
            with patch("run.subprocess.check_output",return_value=b"TestMac"), patch("run.subprocess.run",side_effect=execute) as exe:
                self.assertEqual(run(args),0)
                self.assertEqual(run(args),0)
                self.assertEqual(exe.call_count,1)
                ledger=json.loads((args.run/"ledger.json").read_text())
                entry=ledger["entries"][0]; attempt=entry["attempts"][-1]
                entry["state"]="Running"
                (args.run/attempt["directory"]/"verified.json").unlink()
                atomic(args.run/"ledger.json",ledger)
                self.assertEqual(run(args),0)
                self.assertEqual(exe.call_count,1)
                wav.write_bytes(b"changed")
                with self.assertRaises(ValueError): run(args)


if __name__ == "__main__":
    unittest.main()
