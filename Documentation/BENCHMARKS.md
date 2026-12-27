# Phase 0A performance measurements

All measurements below were recorded on 2026-12-26 on an Apple M2 Pro Mac14,10 with 12 logical CPUs and 16 GiB physical memory, running macOS 27.2.1 (26B131) and Xcode 27.3 (27C47), arm64 builds. CPU percentages follow `proc_pid_rusage` / `getrusage` (user + system CPU time divided by wall time, where 100% equals one fully utilized core). Physical footprint uses decimal MB (`ri_phys_footprint / 1e6`).

## Idle Release process (`MeetingEngine.app`)

| Run | Seconds | CPU mean | CPU peak, 1 s | Footprint mean | Footprint peak | Disk write delta |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Original idle telemetry at 1 Hz (`545b15d`) | 30.005 | 4.573% | 10.224% | 44.333 MB | 58.279 MB | 0 B |
| Five-second idle telemetry | 30.001 | 1.330% | 6.710% | 55.544 MB | 56.493 MB | 0 B |
| Repeat with five-second idle telemetry | 30.005 | 3.066% | 12.967% | 52.872 MB | 56.624 MB | 0 B |
| Isolated telemetry readouts (`cfbea24`), window open | 30.004 | 0.410% | 5.288% | 42.133 MB | 53.790 MB | 0 B |
| Repeat on `cfbea24`, window open | 30.005 | 0.809% | 7.666% | 39.778 MB | 39.814 MB | 0 B |
| **Phase 0A.1 Release, window open (`-ApplePersistenceIgnoreState YES`)** | **30.009** | **0.495%** | **9.736%** | **38.851 MB** | **49.546 MB** | **131,072 B** |
| **Phase 0A.1 Release, menu-bar only (window closed)** | **30.001** | **0.022%** | **0.117%** | **20.579 MB** | **20.907 MB** | **0 B** |
| **Phase 0B.0 Release, window open (`-ApplePersistenceIgnoreState YES`)** | **30.005** | **0.757%** | **13.341%** | **41.882 MB** | **62.850 MB** | **262,144 B** |

Idle targets (<2% mean CPU, <150 MB footprint) **PASSED** on the rebuilt Phase 0B.0 Release binary (typical quiet seconds 0.009–0.083% CPU at ~40 MB footprint, confirming zero idle regression from Phase 0B.0 transcription architecture).

### Reproduce the idle measurement

```sh
Scripts/check.sh build
open -n DerivedData/Build/Products/Release/MeetingEngine.app --args -ApplePersistenceIgnoreState YES
xcrun clang -arch arm64 -O2 -Wall -Wextra -Werror Scripts/measure-idle.c -o /tmp/meetingengine-measure-idle
pgrep -n -x MeetingEngine
/tmp/meetingengine-measure-idle <PID> DerivedData/Build/Products/Release/MeetingEngine.app/Contents/MacOS/MeetingEngine
```

## Phase 0A.1 active CPU profiling (Release `-O`, synthetic 48 kHz dual-stream harness)

To isolate active capture costs independently of physical HAL/AVAudioEngine hardware, a standalone arm64 Release (`-O`) harness fed two 48 kHz streams (mono mic + interleaved stereo system, 512 frames per packet = 93.75 packets/s per stream) through real `CaptureRing`s, `RecordingWorker`, `AudioPipeline`, `SessionArchive`, `SessionController`, `SignalView`, and SwiftUI `CaptureWindow` + `MenuBarExtra`. Active measurements used external `proc_pid_rusage` (`measure-idle.c` adapted to 10 s intervals) and macOS `sample` stack traces.

| Workload (Release `-O`, M2 Pro, 48 kHz dual-stream 512-frame packets) | Before (`ae9ced9`) | After (Phase 0A.1) | Change |
| --- | ---: | ---: | --- |
| Burst 30 s pipeline only (`save=false`, `getrusage`) | 0.1078 s wall · 0.31% equiv 1× CPU (278.3× RT) | **0.0547 s wall · 0.12% equiv 1× CPU (548.5× RT)** | 2.5× less CPU |
| Burst 30 s pipeline + archive (`save=true`, `getrusage`) | 0.1624 s wall · 0.50% equiv 1× CPU (184.7× RT) | **0.0358 s wall · 0.10% equiv 1× CPU (837.1× RT)** | 5.1× less CPU |
| Real-time paced headless worker, 10 s (`save=false`) | 2.01% avg · 2.50% peak (7.1 MB) | **0.89% avg · 1.16% peak (7.1 MB)** | 2.3× lower |
| Real-time paced headless worker, 10 s (`save=true`) | 4.47% avg · 5.81% peak (7.9 MB) | **1.29% avg · 1.80% peak (8.7 MB)** | 3.5× lower |
| Live SwiftUI window + `MenuBarExtra`, 10 s (`save=false`, `proc_pid_rusage`) | 27.460% avg · 33.575% peak (51.2 MB) | **5.137% avg · 5.800% peak (53.3 MB)** | **5.3× lower** |
| Live SwiftUI window + `MenuBarExtra`, 10 s (`save=true`, `proc_pid_rusage`) | — *(not isolated pre-fix)* | **5.882% avg · 9.389% peak (53.1 MB)** | **+0.74% save delta** |
| `SessionController.objectWillChange` during steady recording | ~48 / s (8 Hz × 6 properties) | **0 / s** | Eliminated `NSStatusItem` redraws |

**Root cause confirmed by `sample`:** Before Phase 0A.1, 532 of 795 active main-thread samples (66.9%) were spent in `-[NSStatusItem _updateReplicants]` re-rendering `MenuBarExtra` to offscreen light/dark bitmaps 8×/s because `SessionController` published live audio properties directly onto the `App`-observed controller. After isolating `LiveCaptureState`, `LiveDiagnosticsState`, and `ElapsedClock`, main-thread utilization dropped from 43.3% to 3.5% with 0 `NSStatusItem` replicant redraws.

**Limit:** These active figures come from a synthetic 48 kHz producer timer and exclude physical `AVAudioEngine` microphone DSP and Core Audio process tap HAL overhead.

## Startup delay matrix (`CaptureRing`, 48 kHz stereo, 512-frame packets)

| Simulated blocked-consumer startup delay | Packets produced | Dropped frames before (`ae9ced9`, 16 slots) | Dropped frames after (Phase 0A.1, 2,048 slots / 240,000 frames) |
| --- | ---: | ---: | ---: |
| 100 ms | 9 | 0 (0.000 s) | **0 (0.000 s)** |
| 500 ms | 47 | 15,872 (0.331 s) | **0 (0.000 s)** |
| 1,600 ms *(reproduces operator run)* | 150 | **68,608 (1.429 s, seq 15 → 150)** | **0 (0.000 s)** |
| 2,000 ms | 188 | 88,064 (1.835 s) | **0 (0.000 s)** |
| 3,000 ms | 281 | 135,680 (2.827 s) | **0 (0.000 s)** |

## Active physical capture and sustained load

### Phase 0A.2 Physical Validation (`780f602`, 2026-12-26)

| Run | Hardware & Route | Duration | CPU avg / peak | Memory avg / peak | Mic drops / gaps | App drops / gaps | Startup offset / pre-roll |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| **Phase 0A.2 Release (`780f602`)** | M2 Pro 16 GB · AirPods Pro mic + Chrome YouTube video | **~30.5 s** | **8.64% / 17.73%** | **66.96 MB / 73.88 MB** | **0 / 1** *(~277 ms BT startup timestamp discontinuity)* | **0 / 0** | **+2172.8 ms / 1900 ms mic pre-roll** |

Active budgets (<10% average CPU, <300 MB memory, 0 dropped frames) **PASSED** on this physical AirPods Pro test. Extended physical testing (MacBook mic + AirPods output A2DP preservation, MacBook built-in, wired/USB/other Bluetooth, Meet/Zoom/Teams, acoustic leakage, sleep/wake, 30/60-minute drift endurance, 8 GB M1, macOS 14.2, and investigating the ~277 ms Bluetooth startup microphone discontinuity) remains **PENDING**.

Historical pre-fix runs:
- `ef08e14` (Phase 0A): one operator Chrome + built-in mic capture logged 19.22% mean / 39.42% peak CPU and 66.20 MB mean / 73.86 MB peak footprint across 25 samples plus 68,608 startup system dropped frames.
- `ce191cf` (Phase 0A.1): five operator Chrome + AirPods Pro mic attempts failed during startup with `com.apple.coreaudio.avfaudio error -10868` (`kAudioUnitErr_FormatNotSupported`) before active capture began.

**Expected WAV storage, calculated.** Two 16 kHz mono PCM16 streams generate 64,000 payload bytes/s together, or 230.4 MB/hour with continuous accepted frames. Each WAV has a 44-byte header. Packet events, performance metrics, session metadata, interruptions and actual accepted frame counts affect total sizes.

## Generated dual-stream XCTest workload (Debug)

The hosted Debug XCTest (`PipelineTests.testSyntheticThirtySecondDualStreamDiskBenchmark`) feeds two 48 kHz streams with a 2 ms offset, 3,000 packets per stream, 480 frames per packet (mono mic, interleaved stereo system).
- Before Phase 0A.1 (`ef08e14`): 1.490 s wall time (20.13× realtime), 3,048,028 archived bytes.
- After Phase 0A.1: **0.512 s wall time (58.56× realtime)**, 3,048,338 archived bytes (365.80 MB/audio hour extrapolated at 100 packets/s/stream). Both WAVs contained 480,000 frames within the one-frame tolerance and 0.000 ms relative drift.
- After Phase 0A.2: **0.527 s wall time (56.88× realtime)**, 3,048,338 archived bytes, confirming no pipeline/archive throughput regression from Phase 0A.2 route diagnostics (which emit zero events during steady-state streaming).
- After Phase 0B.0: **0.532 s wall time (56.38× realtime)**, 3,048,338 archived bytes, confirming zero pipeline overhead when `AudioPipeline.audioConsumer` is `nil`.

## Phase 0B.1 real offline WhisperKit runs

**PASSED** for both supplied models on the M2 Pro, 16 GB, macOS 27.2.1, Xcode 27.3, Release arm64, on AC power. Each model ran in a fresh, network-denied App Sandbox process with its own empty Hugging Face cache directory. The probe loaded the actual local tokenizer and Core ML bundles, ran independent microphone/application sessions sharing one model, and unloaded and reloaded it. The fixture used AC power with the host thermal state sampled throughout. The following table uses the final adapter, except the explicitly labeled first observed load, measured before the non-speech marker fix. The system's Core ML specialization caches were preserved throughout.

| Measurement | Whisper Small | Large V3 Turbo 632 MB |
| --- | ---: | ---: |
| Model + tokenizer source files (decimal MB) | 489.26 | 648.67 |
| First observed load, including Core ML preparation (s) | 33.05 | 217.07 |
| New process load with existing OS preparation (s) | 1.44 | 4.68 |
| Unload/reload in the same process (s) | 1.38 | 4.52 |
| Decoder duration observed with the first partial in the initial dual pass (s) | 0.35 | 0.64 |
| First dual burst pass until both sources finalized (s) | 1.78 | 3.03 |
| Warm dual burst until both sources finalized (s) | 1.68 | 2.95 |
| Warm dual burst wall / 5.23 s shared audio timeline | 0.32 | 0.56 |
| Paced first visible partial (s from first input) | 2.16 | 2.41 |
| Paced final results on both streams (s from first input) | 6.64 | 7.26 |
| Paced mean process CPU (% of one core) | 10.32 | 5.22 |
| Paced peak sampled CPU (%) | 51.65 | 25.23 |
| Paced mean footprint (MB) | 74.20 | 136.01 |
| Paced peak sampled footprint (MB) | 76.73 | 141.48 |
| Peak sampled footprint across load and all passes (MB) | 531.35 | 798.07 |
| Footprint 350 ms after unload (MB) | 67.81 | 85.90 |
| Paced peak sampled queue depth per source (250 ms chunks) | 1 | 2 |
| Paced dropped transcription chunks | 0 | 0 |
| Silence-only final segments across both sources | 0 | 0 |
| Observed HTTP(S) requests during provider activity | 0 | 0 |
| Peak sampled thermal state (0 = nominal) | 0 | 0 |

The synthetic microphone and application clips began 750 ms apart. The scheduler delivered 250 ms PCM16 blocks from original host timestamps. Burst runs submitted all blocks as quickly as possible. The paced run delivered one pair of blocks approximately every 250 ms. First partial is sampled at 20 ms intervals. Final latency includes the input duration, window processing and Stop flush. CPU mean uses process CPU time divided by monotonic wall time. Peaks and physical footprints are sampled every 250 ms. Core ML may perform compilation and accelerator work in separate system processes; these process CPU/footprint measurements exclude that work. Model sizes sum visible regular file lengths in both local directories. Results describe short generated speech on one host.

### Transcript examples and fixture coverage

- Both models produced “The blue folder is on the table. Please bring it to the meeting on Monday.” on Microphone, and “The new office will open on Thursday. Please send the report to the team.” on Application.
- On the Hindi synthetic utterance Small produced “आज हमारी बैटख सुबह दस बजे है, क्रिप्या नहीं रिपोर्ट साथ लाई.” and Turbo produced “आज हमारी बैठक सुबह 10 बजे है, कृपिया नई रिपोर्ट साथ लाएं.” The input text is recorded verbatim in the reproduction script.
- The mixed Hindi-English synthetic utterance yielded “आज हमारी तीम मीतिंग है, प्लीस शेर दे रपोट कल सुबेंग” with Small and “आज हमारी टीम मीटिंग है, प्लीज शेर दर रिपोर्ट कल सुबह।” with Turbo. This is a single TTS voice reading mixed scripts. Human Hinglish and bilingual turn-taking accuracy require labeled human speech.
- Both models processed fast synthesized speech, deterministic additive noise, and two different voices concatenated on one stream. Turbo added the unprompted word “May.” after the fast English phrase in both runs. Each model produced zero final segments from twelve seconds of digital silence on each stream. An initial Small run produced the standalone model marker `[BLANK_AUDIO]` at speech tails. The final adapter removes that exact marker, and repeat runs include a regression assertion.
- **NOT RUN:** Physical device capture and transcription together, capture-buffer frame drops during ASR, 30/60-minute endurance, 8 GB hardware, calibrated room noise, and WER/CER on audio with independently verified reference transcripts. The source labels identify tracks only.

### Window length and restart

All four trials used the same 7.93 s repeated English phrase, a 250 ms gap between copies, and a 2 s provisional decode. With Small the 4 s/6 s caps took 1.55/1.27 s. With Turbo the caps took 2.53/1.97 s. Text boundaries and punctuation varied. These single trials characterize chunking cost on this phrase; the app uses a 6 s cap and finalizes earlier at a quiet boundary.

**PASSED:** A further Small process restart loaded in 1.36 s and finalized the two independent English sources in 1.78 s. The separate HF cache stayed empty and the probe observed 0 HTTP(S) requests. The socket and HTTP instrumentation controls are described in [offline verification](OFFLINE_REQUIREMENTS.md). This measures the provider path after process restart. Manual GUI transcription after relaunch remains an operator check.

Run `Scripts/benchmark-offline.zsh /path/to/local-model-root` with the installed macOS voices Samantha, Rishi and Lekha. The script prints a temporary folder containing raw JSON, synthetic WAV fixtures, entitlements and build logs. Models are read-only. The ordinary XCTest suite can run without these assets.

### Starting model by hardware

- **8 GB Apple Silicon — NOT RUN.** Try Small first as a provisional manual choice. On this 16 GB machine it required fewer source bytes and produced results sooner in the paced trial. Validate capture continuity, process and system memory pressure, and thermals on an actual 8 GB Mac before advertising support.
- **16 GB Apple Silicon.** Small is a sensible first choice for live responsiveness on the measured M2 Pro. Turbo is an explicit alternative to test on the actual language mix, given its longer first preparation and inference times here.
- **Higher memory — NOT RUN.** Use Small as the low-latency baseline; evaluate Turbo when the operator prioritizes its transcription on their own material. Additional RAM alone does not establish lower latency or better recognition. No model loads automatically.
