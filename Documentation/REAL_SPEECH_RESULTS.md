# Real speech results

December 28, 2026. First true word error rates of Oats on real people, scored against human transcripts. Whisper large-v3 turbo (632 MB), M2 Pro 16 GB, network denied.

These figures describe the app **as it was at `87ac513`**. They led to the change in [quiet speech recovery](QUIET_SPEECH_RECOVERY.md), which has its own final figures.

## Real meetings

AMI Meeting Corpus: four people in a room, mostly non-native English, unscripted. Ten minutes from each of six meetings, 9,371 words. Settings had been chosen on other minutes of the "seen" meetings, and on nothing from the held-out ones.

| Version | Microphone | Set | One person talking | Everything | While people overlap |
|---|---|---|---:|---:|---:|
| Before windowing work (`10a4bbe`) | headsets | seen | 31.1% (26.0–36.2) | 38.0% | 58.3% |
| | headsets | held out | 39.0% (27.3–51.7) | 43.8% | 65.7% |
| App at `87ac513` | headsets | seen | 11.5% (9.8–13.3) | 22.2% | 53.3% |
| | headsets | **held out** | **12.7%** (8.7–17.6) | 19.0% | 47.5% |
| | table | **held out** | **42.9%** (36.9–49.9) | 46.5% | 62.7% |
| One full pass, same model | headsets | held out | 8.2% (6.0–11.0) | 13.9% | 39.8% |
| | table | held out | 13.4% (9.5–18.5) | 19.9% | 48.9% |

Ranges are 95% intervals from resampling minutes. Only two meetings are held out, so they say little about other rooms.

What this showed:

- **The live path, not the model, lost most quiet speech.** On the table microphone the same model made 13.4% errors when it was given everything, and 42.9% through the live session.
- **People talking at once** is the hardest part. One channel holds one transcript, so about half of those words are lost whatever the settings.
- **Most errors are missing words**: 904 missed, 323 wrong, 34 added on the table microphone.

## Real Hindi and Hinglish

| Recording | Words | App at `87ac513` | Same word in either script accepted |
|---|---:|---:|---:|
| Hindi sentences read aloud (FLEURS), held out | 2,982 | 48.3% (42.6–54.5) | 47.0% |
| Hindi-English software tutorials (MUCS 2021), held out | 4,165 | 56.9% (44.5–68.4) | 49.2% |

A large part is Hindi written in Urdu script. See [multilingual results](MULTILINGUAL_RESULTS.md).

## Scoring rules

Fixed in `Scripts/RealSpeech/rules.py` before any result was seen:

- Case, punctuation and apostrophes are ignored. English numbers are compared as words. A few informal spellings are equal ("'kay", "okay").
- Hesitations ("uh", "um", "mm-hmm") are removed from both sides, because the model leaves them out on purpose. "Yeah" and "okay" count.
- Words the speaker broke off are not expected. Writing one is an error.
- Speakers are merged in the order their words began. No order is right when people overlap, so those words are also reported apart.
- Hindi vowel signs count. Nukta and chandrabindu spellings are equal. "Either script" compares consonants between a Hindi and an English spelling, so it is rough and never the main figure.

The scorer agrees with the earlier one on 200 random cases and has known-answer tests. Those tests check the scorer, not the model.

## Limits

- The recordings are public, so the model may have met some in training. The owner's calls could score worse.
- FLEURS is read text and MUCS is prepared narration. Neither is Hindi or Hinglish conversation.
- The table microphone is one element of a 2005 array, recorded quietly. A Mac's microphone differs.
- Previews were off in these runs. With previews on, 7 of about 1,160 words differed in an earlier comparison.
- Indian English conversation is not covered. [Svarah](https://huggingface.co/datasets/ai4bharat/Svarah) fits, but needs the owner's own sign-in.

## Sources and evidence

| Source | License | Used |
|---|---|---|
| [AMI Meeting Corpus](https://groups.inf.ed.ac.uk/ami/corpus/) | CC BY 4.0 | transcripts, headset mix, two table recordings |
| [FLEURS](https://huggingface.co/datasets/google/fleurs) `hi_in` test | CC BY 4.0 | 160 of 265 sentences |
| [MUCS 2021, OpenSLR 104](https://openslr.org/104/) Hindi-English test | CC BY-SA 4.0 | first three minutes of 16 recordings |

The owner approved the downloads. They stay in the ignored `DerivedData/RealSpeech/downloads`, with checksums in `Benchmarks/RealSpeech1/DOWNLOADS.SHA256SUMS`. MUCS transcripts and results are not committed, only scores and checksums.

```bash
python3 Scripts/RealSpeech/report.py
```

```bash
python3 Scripts/RealSpeech/test_rules.py
```

Scoring again needs no model. Repeating the runs needs the downloads and the Turbo model: `Scripts/RealSpeech/run.py ami fleurs mucs` after pointing `EVIDENCE` at a new folder.
