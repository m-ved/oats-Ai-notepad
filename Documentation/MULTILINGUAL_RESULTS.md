# Multilingual results

December 28, 2026. Real speakers, Whisper large-v3 turbo, live session of `87ac513`. The app chooses a language again for every window, from the model's hundred or so.

## Recommendation

Let people choose the languages of a meeting, and let the model pick **among those** for each window. "English or Hindi" was the most accurate setting on both real sets and changed nothing for English. The provider supports it (`WhisperKitProvider(detectable:)`). The app does not use it yet, because it needs a setting that the owner has not asked for.

Do not offer "Hindi" as the Hinglish setting.

## Longer speech, held out

| Setting | Hindi, read (2,982 words) | either script accepted | Hinglish tutorials (4,165 words) | either script accepted |
|---|---:|---:|---:|---:|
| Automatic, the app today | 48.3% | 47.0% | 56.9% | 49.2% |
| Always Hindi | 38.6% | 38.1% | 41.7% | 31.8% |
| **English or Hindi** | **36.5%** | **35.3%** | **37.5%** | **27.7%** |

Tuning parts point the same way. Nothing was tuned on either.

- **Script-sensitive** counts "स्लाइड" for "slide" as an error. The MUCS transcripts use both scripts for English words without a rule, so the true figure lies nearer the tolerant column.
- **Why automatic is worse:** Hindi and Urdu sound alike, and the model often answers in Urdu script. Of 233 Hindi lines, 34 were labeled Urdu and 34 English.
- **Why always Hindi is worse than two languages:** it repeats syllables endlessly at some line ends, and turns English into Hindi letters.

## Short utterances

Real utterances of up to two seconds, each alone in its recording, as an answer in a meeting would be.

| Setting | Hindi-English (60 clips, 287 words) | either script accepted | English replies (60 clips, 116 words) |
|---|---:|---:|---:|
| Automatic, the app today | 80.1% | 72.8% | 35.3% |
| English or Hindi | 82.9% | 73.9% | 35.3% |
| Always English | 92.3% | 82.9% | 35.3% |
| Always Hindi | 143.9% | 136.6% | **575.0%** |

- Short Hindi and Hinglish is unreliable under every setting. "English or Hindi" removes Urdu script (15% of letters before, none after) but does not lower the error.
- Always Hindi invents Hindi for a short English "yeah". This confirms the earlier synthetic result for Hinglish.
- Some of the Hindi-English error comes from the clips: MUCS times are whole seconds, so first and last words can be cut. The English replies are single words such as "yeah" and "okay", spoken quietly; 14 of 60 gave no text.
- The new live session joins short answers with what surrounds them, which gives the model more to go on. That is measured on synthetic speech only.

## Synthetic speech

One or two computer voices per language, with the new live session. Useful for spotting a regression, not for judging real speakers.

| | Session of `87ac513` | Released | Short answers: before | Released |
|---|---:|---:|---:|---:|
| English | 2.2% | 3.3% | 0% | 0% |
| Indian English | 6.8% | 6.2% | 10.5% | 5.3% |
| Hindi | 18.2% | **12.4%** | 40.0% | **13.3%** |
| Hinglish | 21.6% | 21.6% | 26.7% | 40.0% |

Hindi short answers improve because they are now read together: "हाँ" was written in Japanese on its own, and correctly beside its neighbors. The Hinglish figure is one clip of 15 words, 4 errors before and 6 now.

## Limits

No recording is a real Hindi or Hinglish conversation. FLEURS is read aloud, MUCS is narrated software lessons. Indian English on real speakers is unmeasured. About one word in three is still wrong in Hindi with the best setting, so Hindi notes need checking.

## Reproduce

Evidence: `Benchmarks/RealSpeech1/fleurs`, `Benchmarks/QuietSpeech1/fleurs`. MUCS and short-clip results stay in `DerivedData`, because MUCS is CC BY-SA. Their counts are below `Benchmarks/QuietSpeech1/languages.json`.

```bash
python3 Scripts/QuietProbe/run.py short
```

```bash
python3 Scripts/QuietProbe/report.py short
```
