# Oats AI-Notepad

Take notes alongside a live transcript on your Mac. Oats captures your microphone and a selected application separately, then transcribes speech locally with WhisperKit. No meeting bot, account or cloud transcription service is required.

**Developer preview** · Apple Silicon · macOS 14.2+ deployment target · SwiftUI · [MIT](LICENSE)

[Quick start](#quick-start) · [Offline models](#offline-whisper-models) · [Benchmarks](#transcription-benchmarks) · [Screenshots](#workspace-preview) · [Privacy](#privacy-and-recordings)

![Oats meeting library with synthetic notes](Documentation/Phase0C1/02-library.png)

## What works today

- Write notes, search retained transcripts, favorite meetings and organize collections.
- Monitor both audio sources, pause capture and control whether to keep audio and transcripts independently.
- Recover interrupted drafts and restore recently deleted meetings.
- Run experimental **Find speakers** on retained audio with separate [SpeakerKit models](Documentation/SPEAKERKIT_MODEL_SETUP.md). Review and correct anonymous labels.
- Copy or export [Markdown and plain text](Documentation/EXPORT_FORMATS.md). Include hidden microphone repeats when you need the full record.

## Quick start

Use an Apple Silicon Mac running macOS 14.2 or later and a compatible Xcode installation. The first build may need internet access to resolve Swift packages. From the repository root, run

```sh
Scripts/check.sh build
open "DerivedData/Build/Products/Release/Oats AI-Notepad.app"
```

Alternatively, open `MeetingEngine.xcodeproj` in Xcode, select the **MeetingEngine** scheme and **My Mac**, then run.

1. Open the meeting workspace and choose a microphone and an application that is playing audio. Browser tabs may share one audio process.
2. For transcription, import the local model folder and load a model. First-time preparation can take several minutes.
3. Choose what to retain, obtain consent from everyone involved and start capture. Grant the requested macOS permissions and check both meters.
4. Stop capture and wait for finalization before exporting. Headphones help prevent playback from reaching the microphone.

## Offline Whisper models

Model weights and tokenizers are supplied separately. Choose one matching pair. The links below point to model assets for manual setup.

| Model | Core ML files | Tokenizer files | First preparation¹ |
| --- | --- | --- | ---: |
| Whisper Small multilingual | [Small](https://huggingface.co/argmaxinc/whisperkit-coreml/tree/main/openai_whisper-small) | [Small tokenizer](https://huggingface.co/openai/whisper-small/tree/main) | ~33 s |
| Whisper Large V3 Turbo compressed | [Turbo 632MB variant](https://huggingface.co/argmaxinc/whisperkit-coreml/tree/main/openai_whisper-large-v3-v20240930_turbo_632MB) | [Turbo tokenizer](https://huggingface.co/openai/whisper-large-v3-turbo/tree/main) | ~217 s |

¹ First-time Core ML preparation on the test M2 Pro. Allow several minutes for Turbo.

Keep the original model folder name and all compiled bundles intact under `LocalModels/`. Place the matching tokenizer files in `LocalModels/tokenizers/whisper-small/` or `LocalModels/tokenizers/whisper-large-v3-turbo/`. Select the parent `LocalModels` folder in the app. Oats AI-Notepad reads these files in place, so keep the folder available.

[Model compatibility](Documentation/MODEL_COMPATIBILITY.md) · [Offline requirements](Documentation/OFFLINE_REQUIREMENTS.md)

## Transcription benchmarks

On held-out AMI table microphone excerpts with one person speaking, the updated live pipeline reduced word error rate from **41.7% to 18.0%**. These are benchmark results from an M2 Pro with 16 GB of memory using compressed Turbo. Overlap, noise and language affect accuracy.

[Quiet speech results](Documentation/QUIET_SPEECH_RECOVERY.md) · [Real speech evaluation](Documentation/REAL_SPEECH_RESULTS.md) · [Multilingual tests](Documentation/MULTILINGUAL_RESULTS.md)

**Known limit** — A [simulated threefold decoder slowdown](Documentation/NOISY_ROOM_LOAD.md) caused sustained microphone transcription loss. Performance on 8 GB Macs and live hardware acceptance remain unverified.

## Workspace preview

Production screens with synthetic data.

| Live notes and transcription | Speaker corrections |
| --- | --- |
| ![Meeting workspace](Documentation/Phase0C1/09-active-synthetic.png) | ![Speaker labels](Documentation/Phase1A/15-speakers.png) |

The [separate design prototype](UI-Preview/README.md) includes simulated features such as meeting chat and enhanced summaries.

## Privacy and recordings

Notes autosave as plain JSON on your Mac. Audio and transcript retention are separate choices. Check your settings before each meeting. Manage retained audio in Recordings. Exported files are independent copies.

[Storage details](Documentation/MEETING_STORAGE.md) · [Recovery](Documentation/CRASH_RECOVERY.md) · [Echo filtering](Documentation/ECHO_FILTER_VALIDATION.md)

## Development and testing

Run the automated tests and synthetic audio leakage checks from the repository root.

```sh
Scripts/check.sh test
python3 Scripts/measure-leakage.py self-test
```

[Architecture](Documentation/ARCHITECTURE.md) · [Transcription providers](Documentation/PROVIDER_GUIDE.md) · [Hardware tests](Documentation/TESTING.md) · [Known issues](Documentation/KNOWN_ISSUES.md) · [Roadmap](ROADMAP.md)

## License

Oats AI-Notepad is available under the [MIT License](LICENSE). See [dependency licenses](Documentation/DEPENDENCY_LICENSES.md) for third-party terms.
