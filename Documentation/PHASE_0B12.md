# Phase 0B.1.2 · Capture reliability and benchmark observability

## Capture

On a timer error, RecordingWorker now stops the producers and cancels the timer on its owning serial queue before it calls the failure observer. The existing controller still handles consent, interruption messaging and explicit resume. A late suspend sees a stopped worker. A failed final drain still closes the old transcript epoch. A failed pipeline boundary prevents reactivation of the damaged epoch. HAL callback teardown continues to stop the unit/IOProc before releasing callback storage.

During Bluetooth settle, retired microphone rings retain their original format, timestamps and sequence offset. The first worker drain delivers them oldest first, before the new ring. A failed startup invalidates the unopened run's buffered audio. The startupQueue diagnostic distinguishes unread, preserved, intentionally invalidated and unexpectedly lost frames. Session summaries retain the startup counters for no-save in-memory inspection or opt-in archival. Queue-loss events are counted separately from packet-clock discontinuities so one loss observed both ways does not inflate the clock-gap count. Pre-roll is clipped to the nearest native frame at the first common host time; unresolved startup frames are reported if the bounded timestamp buffer fills. A format change or measured host gap goes through the existing timeline logic. The earlier physical 277 ms gap remains unattributed.

## Running the second-generation benchmark

The existing v1 launcher, monitor, manifests, executable and results belong to Grok's historical run. The v2 tools use a separate output directory. Developer tooling uses system Python and Swift. The shipping app requires neither a Python installation nor a model download.

From the repository root, the following example starts with the boundary and pause experiments. Supply an existing local package checkout cache, both verified reference models and Grok's generated synthetic source assets. Choose fresh output paths. Run after the historical writer and its launcher have exited.

```zsh
suite="$TMPDIR/meetingengine-suite-v2"
run="$TMPDIR/meetingengine-run-v2"
derived="$TMPDIR/meetingengine-probe-v2"
python3 Scripts/BenchmarkV2/prepare.py Benchmarks "$suite" --experiments B,H
Scripts/BenchmarkV2/build-probe.zsh "$derived" "$PWD/LocalModels" "$run"
probe="$derived/Build/Products/Release/Oats AI-Notepad.app/Contents/MacOS/Oats AI-Notepad"
python3 Scripts/BenchmarkV2/run.py "$suite" "$run" LocalModels "$probe" --experiments B,H
```

To export a v2 run as Markdown and JSON, call Scripts/BenchmarkV2/compare.py with the run folder and a fresh output directory. Repeated --fixture arguments to run.py select only changed cases.

The suite builder accepts a fresh destination outside the original benchmark tree or in its dedicated History directory. The signing step grants the probe access to the selected local model and run directories, with App Sandbox enabled and no network-client entitlement. The Python runner verifies input files, creates each attempt's transient raw PCM and starts the native probe. Each fixture has its own model load. Loading and audio processing are displayed separately. Model and application remain offline.

Open **Oats AI-Notepad Benchmark Monitor.app** in DerivedData/Phase0B12-Validated and choose the run folder. The standalone arm64 monitor has no developer-runtime requirement. Developers can rebuild it with Scripts/BenchmarkV2/build-monitor.zsh. Scripts/BenchmarkV2/watch.command also accepts a run folder and uses the compiled monitor when present. It shows audio actually consumed after successful submission, per-fixture elapsed time, recent throughput and estimated finish, process CPU and footprint, thermal state, queue depth, last inference, heartbeat and the complete fixture list. The overall bar weights fixtures by eligible audio duration, with a fixture-count fallback for earlier ledgers. Failed fixtures stay visible and do not count as successful coverage. A pause's intentionally excluded frames are outside the eligible ASR duration. A fixture's completed source stops constraining the slower source. Processing can reach 100% during finalization. Queue loss fails the fixture. A long outstanding decode or stale heartbeat raises a warning. The monitor only reads files and never controls the inference process.

A single lock covers the writer and probe child. The ledger records unique attempt directories and states. The original run identity pins the model/tokenizer bytes, suite manifest, probe binary, scoring/runner source, hardware, OS, fixture IDs and pacing mode. Reopen the identical command to continue pending fixtures. A successful native result can be recovered even after coordinator interruption during scoring. Failed or interrupted attempts require explicit `--retry`. All earlier attempts remain available. A changed binary, manifest, input or corrupt completed row prevents a silent resume.

## Accuracy and frame accounting

The corrected I generator reserves a marker at each minute, emits only whole utterances that fit and pads the remaining time. Each sentence has source frame bounds. Experiment B uses a voiced carrier and matched isolated target; each result must prove the cap frame falls inside its target or outside its control. Experiment H splits at exact frame positions, advances the source clock through pauses, separates simulated recorded frames from ASR delivery and scores only the permitted reference. H exercises scheduler semantics in a file probe. Physical HAL/UI pause acceptance uses the operator protocol.

Scores use NFC, case folding, Unicode letter/mark/number tokens, code-point CER without spaces, and exact whole-token target matching. Script differences remain visible. Timed marker matching consumes a whole marker only once, recognizes number words and digits and uses segment-time bounds. It cannot provide word-level alignment. Paired boundary measurements use target accuracy because the lead-in is clipped. Mixed single-channel overlap still needs a speaker-aware oracle. No algorithm settings in production inference changed.

## Historical archive and verification

After all eight historical endurance rows are committed and the logs close, run the command below. It verifies SHA-256 against the manifest, copies original fixtures, generator intermediates, reports and metadata into a new archive, reconstructs endurance PCM from source clips and rescores saved outputs. The resulting comparison JSON preserves all fixture IDs, exclusions and the original WER. The Markdown table summarizes endurance. Existing archives are never overwritten. If the original launcher exited early, verify that no replacement writer exists before using `--closed-partial` to preserve a partial run. Keep this local evidence directory when transferring the project.

```zsh
python3 Scripts/BenchmarkV2/archive.py Benchmarks Benchmarks/History/original-and-rescore-v2
python3 Scripts/BenchmarkV2/test_tools.py
```

Earlier independently reconstructed Small WER was 9.17% at 15 minutes and 8.59% at 30 minutes. Five minutes ends inside a sentence; its final-word sensitivity is 9.85–11.79%. See the [integrity review](BENCHMARK_INTEGRITY_REVIEW.md).

## Physical acceptance and handoff

Use the verified shipping Release build and the [operator procedure](PHYSICAL_TRANSCRIPTION_VALIDATION.md). It covers both models and microphone routes, Chrome audio, English/Hindi/Hinglish, overlap, silence, pauses and export. Capture requires fresh operator authorization. Hardware acceptance, the 8 GB baseline, macOS 14.2 runtime and a monitor-on/off energy comparison remain open. The proposed next milestone is physical dual-source acceptance followed by a matched, verified-cut comparison on the same M2 Pro.
