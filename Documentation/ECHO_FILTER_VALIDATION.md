# Echo filter validation

December 28, 2026. When a call plays through the Mac's speakers, the microphone hears it and the same words are transcribed twice. The app hides the microphone's copies. An independent review of `84d1cbf` showed that the filter also hid a person's objection. It is replaced.

**Update, same day.** A second review reproduced two more losses in the replacement: a part of a longer sentence ("Approve the final release" inside "Do not approve the final release") and other words with the same letters ("nowhere" and "now here"). Both are fixed. The rule and results below are current.

## The defect

After three real echoes, the application said "We should release this on Friday." and the microphone "We should NOT release this on Friday." The second line was hidden. The filter accepted lines that shared 60% of their words in order, with up to two new words in a row. "Not" is one word.

This was not one unlucky sentence. Of 55 written cases that must stay visible, the old filter hid **51**.

## The rule now

A microphone line is hidden only if all of these hold:

1. It says one or more **whole sentences** the application played, with the same words and the same breaks between them, nothing added, left out or changed. A sentence starts and ends at a full stop, question mark or danda in the application's text. A comma or "..." is not an end, and a question is not a statement.
2. It starts and ends within 1 s of where the application said it. An echo is simultaneous. A person repeating a sentence has to hear it first.
3. It has at least four words. Shorter lines are often real answers.
4. The meeting contains at least three such copies.
5. It is not the middle of the person's own sentence, split over two lines ("I would not", then "approve the final release").

A line that passes everything except rule 1 or 5, because it is part of a sentence or divides the letters into other words, is **shown and marked "Possible echo"**. It is never hidden and always exported.

There is no list of negations or numbers. Such a list is never complete, least of all across English, Hindi and Hinglish, so any difference keeps the line. Signs that change a value count as differences: `$50,000` and `€50,000`, `1.5` and `15`, `3%` and `-3%`, "we're" and "were". Only capitals, commas and ँ for ं are ignored. "Set up" and "setup" used to count as equal. They no longer do, because "now here" and "nowhere" looked the same to that rule.

Nothing is deleted. The full transcript is always saved.

| Control | Effect |
|---|---|
| Preferences, **Hide microphone lines that repeat the application audio** | Turns hiding off everywhere |
| **Show** on a meeting | Shows its hidden lines |
| Share, **Include repeated microphone lines** | Exports and copies everything |
| Any export that leaves lines out | Ends with a sentence saying how many |

## Results

| Evidence | Reviewed filter (`87ac513`) | Now | Marked "Possible echo" |
|---|---:|---:|---:|
| Written lines that must stay visible, wrongly hidden | 26 of 95 | **0 of 95** | 26 |
| Written echoes hidden | 12 of 12 | 12 of 12 | |
| Decoded audio, own speech hidden | 0 of 36 | **0 of 36** | 0 |
| Decoded audio, echoes hidden | 38 of 51 | 31 of 51 | 7 |
| Decoded with the new live session, own speech hidden | | **0 of 37** | 0 |
| Decoded with the new live session, echoes hidden | | 30 of 50 | 4 |

The written cases now include missing negations at either end of a sentence, cut-off phrases, word breaks, names, numbers, agreement followed by disagreement, and speaking at the same time, in English, Hindi and Hinglish. They were made alongside the rule, so they are regression tests. In Hindi the model often leaves out the danda. Without it no one can tell where a sentence began, so Hindi echoes are marked and not hidden.

What is still hidden: a person who says exactly the same whole sentence as the call at the same moment. The words stay in the transcript under the application.

### First repair, for the record

Recall is the share of echo-only lines that are hidden. A false positive is a hidden line that contains the person's own speech. The second matters more.

| Evidence | Old: echoes hidden | New: echoes hidden | Old: own speech hidden | New: own speech hidden |
|---|---:|---:|---:|---:|
| Written cases, `Tests/EchoCases.json` | 10 of 10 | 10 of 10 | **51 of 55** | **0 of 55** |
| Decoded audio, tuning set | 12 of 12 | 11 of 12 | 6 of 9 | 0 of 9 |
| Decoded audio, held out, English | 27 of 28 | 23 of 28 | 13 of 18 | 0 of 18 |
| Decoded audio, held out, Hindi | 7 of 7 | 4 of 7 | 5 of 5 | 0 of 5 |
| Decoded audio, held out, Hinglish | 4 of 4 | 0 of 4 | 3 of 4 | 0 of 4 |
| **Decoded audio, all** | **50 of 51 (98%)** | **38 of 51 (75%)** | **27 of 36 (75%)** | **0 of 36 (0%)** |
| The owner's exported test, echo only | 19 of 20 | 12 of 20 | no own speech in it | no own speech in it |

What this does and does not show:

- **0 of 36 is not proof of zero.** With 36 lines, a true rate of up to about 8% would often give the same result.
- **The written cases were made alongside the rule.** They are regression tests. The held-out sets are the fairer measure.
- **The settings were not tuned.** One second, four words and three copies were set before any audio was decoded. Tolerances of 1.5 and 2 s hid one more echo and no own speech. 4 s hid one line of own speech. 1 s stays, because someone can repeat a short sentence quickly.
- **Decoded audio** means synthetic voices, a simulated laptop speaker and room at -16 to -24 dB, and the real Turbo model on both channels. The replies were written to resemble the line before them.
- **A line counts as own speech** when the person talks for at least 0.25 s and a fifth of it. One line with 0.3 s of a reply at its end counts as echo.

Echoes that stay visible were misheard ("Decatur needs a list" for "The caterer needs a list"), too short, or in a meeting with fewer than three exact copies. In Hindi and Hinglish the two channels often spell the same word differently, so recall is low. **Headphones remain the real remedy.**

## What no text filter can repair

The echo also spoils recognition. The owner's reply overlaps the call and Whisper sometimes writes the call's sentence instead:

| Said into the microphone | Written |
|---|---|
| We **can't** remove the old button | We **can** remove the old button |
| We will need **twenty** volunteers | We will need **12** volunteers |
| मुझे **नहीं** लगता है कि यह plan काम करेगा | मुझे लगता है कि यह प्लाइन काम करेगा |

In 8 of 36 replies, the word that made the reply different never reached the transcript. Three of those are Hinglish spelling errors. The other five change the meaning.

## Acoustic echo cancellation, evaluated

The application channel is a clean copy of what the speakers play, so the echo can be subtracted from the microphone before recognition. `Scripts/EchoProbe/cancel.py` tries this offline with a textbook adaptive filter. It is not in the app.

| Simulated meetings | Echo in the microphone | After cancelling |
|---|---:|---:|
| Echo level | -32 to -41 dB | 18 to 23 dB lower |
| Replies whose telling words were written | 28 of 36 | **34 of 36** |

The two still lost are spelling errors. This is the best case: the simulated room is linear, nothing moves, and both channels share one clock. A laptop speaker distorts, people move, Bluetooth adds changing delay, and the clocks drift.

| Option | For | Against |
|---|---|---|
| Subtract the application channel in the recognizer's copy only | Uses audio the app already has. Leaves capture and kept recordings untouched. | Needs alignment, drift tracking and care when both sides talk |
| macOS voice processing on the microphone | Maintained by Apple | Changes the capture path and can alter other audio. Capture is stable and should stay so. |
| An open-source canceller such as WebRTC's | Proven on calls | A new C++ dependency, plus a license and size review |

**Recommendation:** the first option, as its own phase, with the text filter kept as a backstop. The gate should be a consented recording through real speakers in which the owner contradicts the call. None of the options has been tested on real hardware.

## Reproduce

```bash
python3 Scripts/EchoProbe/written.py
```

```bash
python3 Scripts/WindowProbe/report.py
```

The first runs the written cases through both filters. The second rescores the saved audio evidence in `Benchmarks/Phase1A1`. `testWrittenEchoCases` and `testChangingAnySingleWordKeepsTheLine` run with the app's tests.
