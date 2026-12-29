<div align="center">

# Oats AI-Notepad

**Open-source meeting notes and offline transcription for Apple Silicon Macs**

Write notes while you talk. Search the transcript later. Export both as Markdown.

[![License: MIT](https://img.shields.io/badge/License-MIT-2E6B47?style=flat-square)](LICENSE)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-Native_macOS-273D35?style=flat-square)](Sources/UI)
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-macOS_14.2%2B-273D35?style=flat-square)](#quick-start)
[![Contributions welcome](https://img.shields.io/badge/Contributions-welcome-2E6B47?style=flat-square)](#contribute)

[**Build from source**](#quick-start) · [See the results](#benchmarks) · [Explore the code](#contribute) · [Report a bug](https://github.com/m-ved/oats-Ai-notepad/issues/new)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Documentation/Phase0C1/03-transcript-dark.png">
  <img src="Documentation/Phase0C1/09-active-synthetic.png" alt="Oats on macOS showing meeting notes alongside a timestamped transcript" width="100%">
</picture>

Oats captures your microphone and a selected app on separate channels. WhisperKit transcribes both on your Mac. Once you have the models, you can work offline without an account, API key, subscription or meeting bot.

**Developer preview** · Build with Xcode. The screenshots use sample meetings from the production app.

## Benchmarks

| What we measured | Result | Test conditions |
| --- | ---: | --- |
| [Time to first visible text](Documentation/PHASE_1A2_RESULTS.md#live-speed) | **2.16 s** median | 3.90 s at the 95th percentile in a 30-minute simulated meeting |
| [Audio dropped during transcription](Documentation/PHASE_1A2_RESULTS.md#live-speed) | **0 chunks** | Two channels at live speed with previews enabled for 30 minutes |
| [Table microphone word error rate](Documentation/QUIET_SPEECH_RECOVERY.md) | **41.7% → 18.0%** | Before and after the quiet-speech fix, measured on 2,484 words from held-out AMI recordings during single-speaker passages |

Tests ran on an M2 Pro with 16 GB of memory and compressed Whisper Large V3 Turbo. On [six real AMI meetings](Documentation/SPEAKER_BENCHMARK_RESULTS.md#real-meetings) totaling 184 minutes, experimental speaker labeling found the exact speaker count in **4 of 6** meetings and measured **16.2% diarization error**. That measures who spoke when, separately from transcription accuracy.

> [!IMPORTANT]
> Background noise can produce incorrect text. In a [stress test with decoding slowed threefold](Documentation/NOISY_ROOM_LOAD.md), the microphone queue overflowed and lost audio. Live hardware acceptance, 8 GB Macs and the minimum macOS version still need testing.

[Real meeting results](Documentation/REAL_SPEECH_RESULTS.md) · [Hindi and Hinglish](Documentation/MULTILINGUAL_RESULTS.md) · [Benchmark scripts](Scripts/)

## From conversation to Markdown

| Find a past meeting | Review who said what |
| --- | --- |
| [![Meeting library with recent notes and collections](Documentation/Phase0C1/02-library.png)](Documentation/Phase0C1/02-library.png) | [![Transcript with editable speaker labels](Documentation/Phase1A/15-speakers.png)](Documentation/Phase1A/15-speakers.png) |
| Search saved transcripts, organize notes into collections and favorite meetings you return to. | Run **Find speakers** on retained audio, then rename speakers or correct individual lines. |

- **During a call** — Watch [both audio meters](Documentation/Phase0C1/10-floating-panel.png), pause capture and type notes beside the live transcript.
- **After a call** — Copy notes or [export Markdown and plain text](Documentation/EXPORT_FORMATS.md) with optional timestamps. Include hidden microphone repeats when you need the complete record.
- **After an interruption** — [Recover unfinished drafts](Documentation/CRASH_RECOVERY.md) or restore meetings from [Recently Deleted](Documentation/Phase0C1/13-deleted.png).

## Quick start

You'll need an **Apple Silicon Mac**, macOS 14.2 or later and a compatible Xcode installation. The first build may need internet access to fetch Swift packages. You can try the notes workspace before installing any AI models.

```sh
git clone https://github.com/m-ved/oats-Ai-notepad.git
cd oats-Ai-notepad
Scripts/check.sh build
open "DerivedData/Build/Products/Release/Oats AI-Notepad.app"
```

Prefer Xcode? Open `MeetingEngine.xcodeproj`, select the **MeetingEngine** scheme and **My Mac**, then run.

### Set up offline transcription

Model weights and tokenizers are separate downloads. Pick one row and download the complete Core ML folder plus `tokenizer.json` and `tokenizer_config.json` from the matching tokenizer link.

| Model | Core ML folder | Tokenizer files |
| --- | --- | --- |
| Whisper Small multilingual | [Small](https://huggingface.co/argmaxinc/whisperkit-coreml/tree/main/openai_whisper-small) | [whisper-small](https://huggingface.co/openai/whisper-small/tree/main) |
| Whisper Large V3 Turbo compressed | [Turbo 632 MB](https://huggingface.co/argmaxinc/whisperkit-coreml/tree/main/openai_whisper-large-v3-v20240930_turbo_632MB) | [whisper-large-v3-turbo](https://huggingface.co/openai/whisper-large-v3-turbo/tree/main) |

1. Put the original Core ML folder inside `LocalModels/`. Keep the folder name and compiled bundles intact.
2. Put the two tokenizer files in `LocalModels/tokenizers/whisper-small/` or `LocalModels/tokenizers/whisper-large-v3-turbo/`.
3. In [Local models](Documentation/Phase0C1/06-models.png), choose the parent `LocalModels` folder and load the model. First-time preparation can take several minutes. Keep the folder available for future sessions.

**Optional speaker labels** require [separate SpeakerKit models](Documentation/SPEAKERKIT_MODEL_SETUP.md) and retained audio. You can transcribe without them.

### Start your first meeting

Choose your microphone and a playing application, confirm everyone's consent, select what to keep and start capture. Grant the requested macOS permissions and check both meters. Headphones reduce microphone echo. Browser tabs can share an audio process, so check what else is playing.

## Privacy and storage

Oats autosaves notes as plain JSON in `~/Library/Application Support/MeetingEngine/Notes/`. Anyone with access to those files can read them. You choose separately whether to retain raw audio and the final transcript for each meeting.

Manage kept audio under **Recordings**. Exported files are independent copies. Review the [storage format](Documentation/MEETING_STORAGE.md), [echo filter](Documentation/ECHO_FILTER_VALIDATION.md) and [offline requirements](Documentation/OFFLINE_REQUIREMENTS.md).

## Contribute

Oats is an MIT-licensed Swift and SwiftUI project. A reproducible bug report, a small regression test or a clearer setup guide is a useful first contribution.

| Want to improve… | Start here |
| --- | --- |
| Capture reliability on slower Macs | [Audio scheduler](Sources/Transcription/AudioChunkScheduler.swift) · [Overload experiment](Documentation/NOISY_ROOM_LOAD.md) |
| Quiet speech and multilingual accuracy | [Transcription pipeline](Sources/Transcription/) · [Real speech scoring](Scripts/RealSpeech/) |
| Speaker corrections and echo filtering | [Speaker code](Sources/Speakers/) · [Regression tests](Tests/SpeakerTests.swift) |
| Accessibility and keyboard navigation | [Production SwiftUI views](Sources/UI/) · [UI tests](Tests/WorkspaceVisualTests.swift) |

Fork the repository, create a branch and run the checks from the project root.

```sh
Scripts/check.sh test
python3 Scripts/measure-leakage.py self-test
```

[Open an issue](https://github.com/m-ved/oats-Ai-notepad/issues/new) with your Mac chip, memory, macOS version, model and steps to reproduce. Use synthetic examples and remove personal paths. Keep private recordings, transcripts, credentials and model weights out of issues and pull requests.

For a pull request, explain the user-visible change, list the tests you ran and include screenshots for UI changes. The [design prototype](UI-Preview/) is separate from the app. Its meeting chat and generated summaries use simulated data.

[Architecture](Documentation/ARCHITECTURE.md) · [Provider guide](Documentation/PROVIDER_GUIDE.md) · [Testing](Documentation/TESTING.md) · [Known issues](Documentation/KNOWN_ISSUES.md) · [Roadmap](ROADMAP.md)

## License

[MIT](LICENSE) © 2026 m-ved. Third-party libraries and model weights have [their own licenses](Documentation/DEPENDENCY_LICENSES.md).
