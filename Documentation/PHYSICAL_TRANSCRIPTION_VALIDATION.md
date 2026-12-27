# Physical dual-source transcription acceptance

**Status: not yet tested.** An operator with access to the Mac and permission to record both sources must run this after the endurance benchmark releases the machine. The earlier 30.5-second AirPods + Chrome capture-only test had zero mic/app dropped frames, one ~277 ms startup mic gap and 8.64% average CPU. It did not exercise live inference. The criteria below are proposed diagnostic gates.

## Set up four independent runs

Use an arm64 Release app, M2 Pro / 16 GB first. Record app commit, macOS, model folder ID, cache/load state, route, sample rates and elapsed time. Use headphones throughout. Use a locally stored, consented speech clip played in Chrome so the test works offline. Prepare a paper script for each source with six distinctive anchor phrases, two each in English, Hindi and mixed Hinglish. An example pair is “blue folder Monday” on mic and “green ticket Thursday” in Chrome. Use different names, dates and numbers per source. Agree the accepted Hindi/Latin spellings before listening to the transcript.

| Run | Explicitly selected model | Input | Output / application |
|---|---|---|---|
| 1 | Whisper Small | MacBook microphone | AirPods / Chrome |
| 2 | Whisper Turbo compressed | MacBook microphone | AirPods / Chrome |
| 3 | Whisper Small | AirPods microphone | AirPods / Chrome |
| 4 | Whisper Turbo compressed | AirPods microphone | AirPods / Chrome |

1. Disconnect network after placing the clip and model locally. Choose **Transcribe locally**, choose the model folder, select the model, then **Load**. Select the intended microphone and the Chrome audio-producing process. Check consent and saving choices. Enable local diagnostic saving only with operator agreement. Log whether Chrome playback survives AirPods input activation.
2. Start capture. Leave 10 seconds of silence, speak mic-only, then play Chrome-only. Include English, Hindi and Hinglish on each. Next speak one distinct phrase over Chrome for at least three seconds. Watch both source labels and note time to first visible words and final.
3. Pause **transcription only**. After pause takes effect, speak and play distinctive paused-only anchors. Check the capture meters continue, wait five seconds, resume transcription, then supply fresh anchors on both sources. Finals from pre-pause audio can arrive after the click.
4. Pause **recording**. Supply a second pair of excluded anchors while recording is paused. Resume explicitly with the original sources and deliver a final permitted phrase on each. Speak the last words immediately before Stop. Wait for finalization. Copy the transcript and export using the available format. With saving enabled inspect the session JSON and diagnostics locally.
5. Compare final UI, copy and export against the script by source. Record actual wording and script separately for Hindi and Hinglish. Repeat the same stimuli and timing for each row. Preserve only consented local evidence and share a redacted score sheet.

## Acceptance sheet per run

| Check | Proposed pass condition | Record |
|---|---|---|
| Route and capture | Both selected streams active; Chrome playback survives; zero dropped microphone/application frames and no unaccounted gap after startup. Record startup offset, pre-roll and every startup discontinuity separately. | Routes, rates, frames, gap times, error codes |
| Source attribution | At least 5 of 6 anchors on each source, at least one per language per source, both overlap anchors on their intended sources and zero cross-source unique anchors. | Matched/expected and wrong-source counts, tolerated spellings |
| Silence and pauses | Zero words attributable to digital-silent Chrome during silent interval, zero invented speech in the quiet mic interval, zero paused-only anchors, both post-resume anchors present. ASR-only pause retains audio capture; recording pause excludes paused audio. | Time ranges, meters, exported discontinuities if available, archive checks if consented |
| Responsiveness | First visible text within 4 s of clear speech and last permitted phrase finalized within 5 s of Stop as initial targets. No unfinalized partial after completion. | Timed observations separately by source, final lag, backlog, ASR drops |
| Export | Both sources and final phrases present, times monotonic per source and within session duration allowing measured clock precision. Copies and exports agree on final wording and source ordering for equivalent views. | Format, source labels, final counts, timestamp discrepancy |
| Resources | Record process mean/peak CPU and footprint using the same sampling method across all four runs, load separate from steady state. Zero ASR drops or unexplained lost coverage. | Sample interval, phase duration, footprint, queue depth, pressure and thermal state |

Mark each check passed, failed, blocked or unrun. A boundary or transcription error should include its source, expected and observed words, relative time and model. A permission denial, unavailable route or missing diagnostics is a blocked or unmeasured item. A four-run pass establishes a short physical baseline on this machine. Test longer sessions, 8 GB hardware and macOS 14.2 separately.
