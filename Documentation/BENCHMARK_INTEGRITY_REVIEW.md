# Phase 0B.1.1 benchmark integrity

**Decision.** Preserve the original runs. The endurance word error rate (WER) measures a mismatch between the supplied answer key and the audio. The boundary experiment does not exercise the intended six-second cut. Neither result justifies a production decoder change.

## Endurance investigation

**Independently measured** from the local WAV payloads, suite manifest and Small paced JSON. Read each WAV as mono PCM16, search its payload for non-overlapping, byte-identical copies of A-en-30s, then split the manifest text at the minute markers. Every complete reference body equals the entire 151-word A-en-60s text. The actual 30-second body has five sentences and 76 words. The first two copies start at 2.4559375 and 32.7059375 seconds. The saved hypotheses repeat the short body. The extra 75 words per copy explain most of the apparent loss.

| Duration | Complete identical bodies + final partial | Printed body references | Reference / hypothesis words¹ | Raw Small WER | WER sensitivity² |
|---|---:|---:|---:|---:|---:|
| 5 min | 9 + 1 | 10 | 1,535 / 773 | 55.70% | 9.85–16.08% |
| 15 min | 28 + 1 | 29 | 4,454 / 2,288 | 53.93% | 9.17–11.17% |
| 30 min | 56 + 1 | 57 | 8,757 / 4,533 | 52.95% | 8.59–10.37% |
| 60 min | 113 + 1 | 114 | 17,514 / pending | pending | pending |

¹ Whitespace counts. The three saved rows report zero scheduler drops and zero lost queue coverage. Those counters do not measure recognized speech.

² Independent calculation on the existing hypothesis. Lowercase ASCII alphanumeric word runs, ordinary word edit distance. Reproduce by replacing every exact A-en-60s text block in the I reference with A-en-30s, retaining all marker texts in order. Evaluate every possible prefix from zero to 76 words for the final clipped body and show the minimum and maximum over those references. The same implementation reproduces all three original raw WERs before replacement. These are sensitivity ranges conditional on the intact body and marker references. An official corrected score requires the actual audible final prefix. Choosing the prefix that best fits the model would bias the result.

**Sentence-level reconstruction and corrected results.** Rebuilt the PCM sequence in memory from the original marker-N.wav files, generator silence intervals and the exact 30-second body, comparing every byte through EOF for all four WAVs. All matched. Located the five sentence clips in the body by the generator's SHA-256 filename convention and exact PCM match. Their ends occur at 3.9706, 10.6017, 16.5106, 22.8979 and 27.5995 s. The 15-minute tail ends at 16.6022 s, in silence after word 43. The 30-minute tail ends at 29.7679 s, in padding after word 76. The shorter reported runner frame counts still end after those sentences. Using those experimentally determined prefixes and the existing Small hypotheses gives **206 edits / 2,246 reference words = 9.17% at 15 minutes** and **385 / 4,482 = 8.59% at 30 minutes**. The five-minute tail ends at 15.8883 s inside sentence three. Restricting the final prefix to 29–43 words narrows its sensitivity to **9.85–11.79%**. The 60-minute tail ends at 24.9901 s inside sentence five. Annotate the final spoken word in the two within-sentence cuts before reporting a single exact score for them. These corrected scores describe this repeated synthetic script and the specified tokenizer.

**Verified by source inspection.** In the I branch of `Scripts/generate-asr-fixtures.py`, PCM is read from the current A-en-30s file, but reference selection prefers an existing on-disk manifest over the newly built in-memory records. The loop also appends a whole reference before truncating PCM to the target. A stale manifest can therefore pair incompatible assets. The exact historical generator invocation is **inferred**. The incorrect pairing in today's files is **independently measured**. Terminal clipping alone cannot explain 57 inflated bodies.

**Reproduction without inference.** In Python, read the suite keyed by fixture ID. Use `wave.open(path).readframes(nframes)` for the body and each endurance WAV. Evaluate `audio.count(body)`, `reference.count(ref60)`, and remove the exact 60-second reference blocks followed by the pattern `Timestamp check at minute [0-9]+\.`. Only whitespace remains. Compare the last body prefix to the WAV tail, then audit the rendered marker and last spoken word by ear or sentence-level frame provenance. Retain both original and corrected scores under separate suite versions.

## Fixture and scoring audit

| Area | Evidence and consequence | Required control for the next suite |
|---|---|---|
| Provenance | Independently hashed 81 primary/secondary files for 75 records. All SHA-256 values match the manifest and all WAV headers declare mono 16 kHz, 16-bit PCM. Swift copies declared digests into results. A matching hash says nothing about the text paired with it. | Verify bytes on opening. Digest reference, event list, executable, generator, run config and scoring version too. |
| Duration | A-en-30s header has 480,000 frames. Small runner reports 29.950625 s. I-5m header has 4,800,000 frames against 299.902625 s fed. Track uses one AVAudioFile read and buffer.frameLength. Exact cause of shorter reads is unverified. | Read until EOF, reconcile decoded and submitted frame counts per source, fail on unexplained differences. |
| A, continuous speech | Generator selects complete sentences, inserts 280 ms gaps and pads. Spoken continuity across actual cuts varies. Accelerated feeds can overflow 48 queued chunks. | Keep paced and burst results separate. Report excluded rows and drops. Use continuous annotated human speech for external validity. |
| B, boundary | Generator renders a prefix but omits its PCM. Isolated target follows leading silence. WindowedTranscriptionSession skips leading nonspeech and starts the cap at the first voiced chunk. Saved final spans cross nominal fixture boundaries, e.g. Small Microarchitecture spans 17–22 s around nominal 18 s. Both models have zero drops on all ten boundary rows. | Use contiguous voiced carrier, matched internal controls and offsets. Record actual window open/close frames and reason. Require every intended target to straddle a verified cap, its control to lie wholly inside, and score whole token sequences. Current substring search accepts longer words, and split detection permits separated or reversed pieces. |
| C, repeats | repetition_preserved counts tokens anywhere. extra_repeats checks adjacent tokens against global counts. Counts can survive a misplaced repeat or miss duplication of a whole phrase. | Align occurrence positions and local n-grams, report true repeats preserved and spurious repeats separately. |
| D/E1/E2 | E1 scores unique vocabulary crossing channels. Shared words, acoustic leakage and silent missing tracks can evade it. D concatenates channels, E2 scores two overlapping voices against a fixed text order. | Score source-specific anchors and recall for D/E1. Use time-local speaker references and order-tolerant scoring for overlap in E2. Keep physical leakage separate. |
| F/G/J | Digital silence and bounded synthetic noise yield zero hallucination fixtures on both models. G summary picks one utterance each for Indian English, Hindi and mixed script. Raw WER preserves combining marks in Python. No transliteration mapping. | Keep literal script accuracy, human-rated intelligibility and language switch/entity accuracy separate. Report sample counts and per-fixture results. Add quiet human voices and noisy nonspeech. |
| H | Both pause types use the same scheduler call, sleep and continue at the old file cursor. Event quantization is up to a chunk, computed stepEnd is unused. Stop compares the partial output with a full-length reference. | Split at actual event frame. Advance wall/source clocks independently. Add consented paused-only negative anchors. Drive the actual recording and ASR controls separately. |
| I, markers | Actual insertion is at the next body boundary after the nominal minute. Scorer searches global substrings, so minute 1 can match minute 10. Compound spoken-number aliases are incomplete. | Emit actual frame offsets. Match normalized complete number and marker phrase once, in order and within a stated tolerance. Report missed, late and duplicated markers. |
| WER/CER | Edit-distance recurrence is standard. Python CER counts normalized Unicode code points without spaces. Swift CER counts normalized Characters including spaces. “Raw unnormalized WER” is already normalized. Numeric equivalent regex can split Devanagari marks and maps forty-two thousand token by token inadequately. | Publish a versioned tokenizer, Unicode normalization form, CER unit, punctuation and numeric policy. Golden tests for diacritics, digits, compound numbers, mixed scripts, empty references, and insertion/deletion ties. |
| Timing and coverage | FirstPartial polls for any timeline segment, so a first final qualifies. Span timestamps are decoder estimates clamped to a window. Finish flush measures drain after last submission. RTF uses wall time/full fixture length, includes pacing and pauses, even on early stop. | Log first partial and final separately, actual frames fed/consumed, voiced time, infer time and per-source lag. Validate against human-labeled onset/end. |
| CPU and memory | Sampling uses process user+system time over wall time (100% = one core), process footprint sampled at 250 ms. Summary averages fixture means equally. Entire WAV and a silent companion can reside in memory. Load-time peaks and system/ANE costs are outside the fixture figures. Swift computes quadratic WER **and CER** after timing, before checkpoint. Long postprocessing can leave the UI apparently idle. | Separate loading, paced decode, flush, scoring and checkpoint time. Stream PCM, bound scoring work, capture duration-weighted CPU and footprint slope. Profile physical capture separately. |
| Failure and resume | Errors read before finish may omit final failures. Resume matches row IDs only, silently tolerates unreadable JSON. Report complete applies to selected subset. Build metadata names a commit excluding untracked harness code. | Save post-finish errors and expected fixture IDs, reject incompatible or corrupt checkpoints. See tracker plan. |

## Model comparison

**Independently recomputed** with the comparison module in memory, merging the current paced rows by ID. No report was regenerated. M2 Pro 16 GB, Release harness, local TTS. Small has three more paced endurance rows than Turbo at this snapshot, so the aggregate CPU and peak footprint columns cover different work.

| Metric | Small | Turbo compressed |
|---|---:|---:|
| English A WER, three paced fixtures | 4.34% | 4.80% |
| Indian English / Hindi WER | 0% / 14.29% | 0% / 14.29% |
| Mixed-script Hinglish WER | 55.56% | 22.22% |
| Technical J macro WER | 21.79% | 19.95% |
| Nominal boundary / control targets | 9/10 / 9/10 | 10/10 / 10/10 |
| A first visible text, mean | 2.087 s | 2.389 s |
| Paced fixture mean CPU / all-row peak footprint | 5.134% / 188.974 MB | 3.620% / 233.883 MB |
| Mean deletion / adjacent-extra-repeat heuristic | 5.25% / 5.41% | 3.66% / 0.06% |
| F hallucination fixtures / E1 contamination detected | 0 / none | 0 / none |

The earlier comparison file gives Small 5.121% CPU and 140.183 MB peak. Its scored snapshot predates the 30-minute row. Peak process footprint during model loading in Grok's separate probe reached 552/760 MB. Use Turbo first for a consenting multilingual M2 Pro trial, keep Small selectable and explicitly loaded. Selection on 8 GB remains untested.

On the identical three paced A fixtures only, the arithmetic mean of the per-fixture CPU means is 4.793% Small and 3.620% Turbo. The highest sampled fixture footprint on that subset is 104.040 and 217.958 MB, respectively.
