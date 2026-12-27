# Benchmark tracker for a future run

**Current behavior verified by source inspection.** watch-endurance.swift reads the paced JSON fixture list and the last log line, invokes lsof and estimates elapsed time from file modification time plus a prior RTF. The PID indicates an open file. It cannot distinguish feeding, decoding, final drain or quadratic post-run CER scoring. Estimate stays below 100% until a row appears. The .command launcher opens a local AppKit window. Preserve that simple entry point.

## Measurement contract

The future runner owns the events. Add a read-only monitor view of a local per-run directory. The capture callback never writes telemetry. A low-frequency sampler publishes an atomic snapshot once per second plus events on phase transitions. Store no audio, recognized text, account data or network addresses.

| User-visible field | Authoritative source and semantics |
|---|---|
| Model, experiment, fixture | Run UUID, immutable manifest IDs, model hash, mode and current attempt. Show preparing/loading/feeding/draining/scoring/checkpointing as distinct phases. |
| Audio completed / total / percentage | Record decoded file length, submitted frames and consumed per-source intervals. Track VAD-skipped silence as examined, failed/dropped spans separately, queued/in-flight spans separately. Show processed seconds as the contiguous accounted watermark for each required stream divided by sample rate. Aggregate timeline progress uses the slower required stream, capped at its own end for unequal durations. Advance beyond a shorter finished stream using the remaining stream. Show loss next to progress. |
| Throughput / ETA | Rolling increase in consumed timeline seconds per elapsed monotonic second, plus separate model decode wall time and audio seconds per decode. Exclude repeated partial decodes from unique coverage. Estimate remaining input from recent stable throughput, label flush/scoring separately, show unknown during startup/stalls. |
| Backlog / CPU / memory | Queue depth, pending window duration, in-flight age per source. Sample process CPU and physical footprint once per second, flag unavailable measurements. |
| Last successful inference / heartbeat | On successful return record monotonic time, source, covered range and UTC display time. Heartbeat includes attempt sequence, phase, last feed/consume/commit and writer identity. Heartbeat alone cannot certify a decode. |
| Completed, failed and interrupted | Use selected fixture list as denominator, explicit terminal states and reasons. A committed final record plus matching digest marks completed. An exited writer without terminal state leaves an interrupted attempt. Silence with no decode can complete normally. |

## Checkpoints and resume

1. Before a run, verify PCM and reference digests, suite and scoring versions, model/tokenizer fingerprint, executable hash, source revision plus dirty patch hash, decoder settings, hardware, pacing and fixture subset. Derive an immutable run identity from these inputs.
2. Give one writer exclusive ownership per run. Persist an append-only event journal and atomic status snapshot. Write the result to a temporary file, flush, validate, rename, then record its digest in the fixture ledger. On startup recover a valid renamed result whose ledger update was interrupted. Retain corrupt or incompatible data for inspection.
3. Resume at **fixture boundaries**. Skip verified complete rows, preserve failed/interrupted attempts and offer an explicit retry of those fixtures only. Replaying half a live Whisper session without serialized model/VAD/timeline state would silently change the experiment. Never launch or kill a job from the read-only monitor.
4. Mark “runner not responding” after a configurable number of missed heartbeats and verify writer identity before claiming exit. Mark “inference may be stalled” only while work is queued or a decode is in flight and its progress exceeds a measured time budget, e.g. max(30 s, 3 × per-model p95 decode duration) for initial trials. Silence, intentional pause, warm-up and scoring have separate status. A stall flag never auto-restarts inference.

## Implementation and acceptance

First introduce a diagnostics-only event schema, single-writer ledger and passive AppKit reader using deterministic simulated events. Then add nonblocking per-source consumption, VAD skip and inference callbacks in the benchmark adapter on a new run. Reuse the existing process sampler. Show large text for model, fixture, processed minutes and state, a progress bar, an expandable diagnostics panel and a visible last-update time. Give state a text label and VoiceOver value. Report missing telemetry as unknown.

Test unequal streams, silent input, backlog, slow healthy inference, dead writer, clock adjustment, slow scoring after 100% audio, crash at each checkpoint boundary and two simultaneous launch attempts. A changed reference or binary must invalidate resume. A completed row must survive restart exactly once. Confirm zero post-completion reruns, monotonic progress within an attempt, tick within two seconds under ordinary load, exact final frame accounting and no more than one second of routine UI latency after a published heartbeat. Compare monitor-on/off overhead in a future isolated paced run. Require zero extra drops and report CPU difference. No changes to the active writer are required.
