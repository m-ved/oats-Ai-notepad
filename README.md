# Oats AI-Notepad

An open-source, fully offline AI meeting notepad for macOS.
Record, transcribe and organize meetings locally on Apple Silicon.

Turn a conversation into a timestamped transcript on your Mac. Oats AI-Notepad captures your microphone and a selected app separately, then runs Whisper locally on Apple Silicon. No meeting bot, account or API key required.

[Explore the separate SwiftUI prototype](UI-Preview/README.md) · Screenshots show the isolated UI preview with sample data.

**Developer preview** · macOS 14.2+ · Apple Silicon · SwiftUI + WhisperKit

[Quick start](#quick-start) · [Offline models](#offline-whisper-models) · [Benchmarks](#transcription-benchmarks) · [Screenshots](#workspace-preview) · [Privacy](#privacy-and-recordings)

**60 minutes of synthetic speech · 60 of 60 timed markers recognized · 6.88–6.96% word error rate** with compressed Whisper Large V3 Turbo on an M2 Pro with 16 GB of memory. [See test conditions](#transcription-benchmarks).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Documentation/Screenshots/15_home_dark.png">
  <img src="Documentation/Screenshots/01_home_light.png" alt="Oats AI-Notepad workspace preview with a meeting in progress, upcoming calls and recent notes organized by folder" width="100%">
</picture>

*Design preview with fictional meetings. The current build opens a capture and transcription window. The workspace pictured here runs in a separate prototype.*

## What works today

- **Follow both sides of a call.** Read live text labeled **Microphone** or **Application**. These labels identify audio sources. Multiple people in the same app still share one label.
- **Transcribe offline.** Choose Whisper Small or compressed Large V3 Turbo. Once the app and model assets are installed, speech recognition runs locally.
- **Pause transcription independently.** Use **Pause transcription** to keep capturing audio, or **Pause** to stop both sources.
- **Keep the transcript you need.** Copy or export the finalized text. Save separate audio files and timing diagnostics only when you choose.
- **Check recording quality.** Monitor both audio levels, dropped frames, timing gaps and resource use during a session.

The production app currently opens a capture and transcription window. Home, notes, calendar, chat and enhanced-note screens live in the separate UI preview and are not yet production features.

## Quick start

Use an Apple Silicon Mac running macOS 14.2 or later and a compatible Xcode installation. The first build may need internet access to resolve Swift packages. From the repository root, run

```sh
Scripts/check.sh build
open "DerivedData/Build/Products/Release/Oats AI-Notepad.app"
```

Alternatively, open `MeetingEngine.xcodeproj` in Xcode, select the **MeetingEngine** scheme and **My Mac**, then run.

1. **Choose your sources.** Play speech in the meeting app, click **Refresh**, then select its audio process and your microphone. Use headphones for the first test.
2. **Load a local model.** Enable **Transcribe locally**, click **Choose model folder**, select your model directory and click **Load model**. Wait for the ready status. You can skip this step for audio-only capture.
3. **Confirm consent.** Once everyone agrees, click **Start capture** and grant the requested macOS permissions. Check that each meter responds to its own source.
4. **Review and export.** Click **Stop** or press **⌘.** and wait for the final words. Choose **Copy transcript** or **Export**.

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

Across **eight real-time-paced runs**, the transcription queue reported **zero dropped chunks**. Turbo had the lower word error rate (WER) at every duration. Lower WER is better.

| Synthetic speech | Small WER | Turbo WER | Timed markers recognized by Turbo |
| --- | ---: | ---: | ---: |
| 5 minutes | 9.85–11.79% | **6.39–8.27%** | 5/5 |
| 15 minutes | 9.17% | **6.81%** | 15/15 |
| 30 minutes | 8.59% | **6.98%** | 30/30 |
| 60 minutes | 8.68–8.77% | **6.88–6.96%** | 60/60 |

The tests replayed a repeated synthetic English script on an M2 Pro with 16 GB of memory. Scores use corrected reference text. The 5- and 60-minute clips end mid-utterance, so those scores are ranges. Live meeting accuracy, simultaneous microphone and app transcription, and performance on 8 GB Macs still need physical validation.

[Full results and scoring corrections](Documentation/PHASE_0B12_RESULTS.md) · [Physical test procedure](Documentation/PHYSICAL_TRANSCRIPTION_VALIDATION.md)

## Workspace preview

These screenshots show the separate SwiftUI prototype with sample data. Named speakers, enhanced notes and the model catalog are design previews. Select any image for a closer look.

| Take notes during a meeting | Follow a multilingual transcript |
| --- | --- |
| [![Active meeting preview with an editable note and recording controls](Documentation/Screenshots/02_active_meeting_light.png)](Documentation/Screenshots/02_active_meeting_light.png) | [![Live transcript preview with English and Hindi conversation](Documentation/Screenshots/03_live_transcript_hinglish.png)](Documentation/Screenshots/03_live_transcript_hinglish.png) |
| **Review enhanced notes** | **Explore local speech models** |
| [![Completed meeting preview with structured notes](Documentation/Screenshots/04_completed_enhanced_light.png)](Documentation/Screenshots/04_completed_enhanced_light.png) | [![Dark mode preview of the local AI model manager](Documentation/Screenshots/18_model_manager_dark.png)](Documentation/Screenshots/18_model_manager_dark.png) |

## Privacy and recordings

**Check the selected process before recording.** Browser tabs can share an audio helper. Audio from other tabs using that helper may appear in the transcript.

Without diagnostic saving, the in-app transcript stays in memory until you clear it, replace it or quit. With saving enabled, Oats AI-Notepad writes separate WAVs, timing records and, when transcribing, `transcript.json` under `~/Library/Application Support/MeetingEngine/Sessions/`. That folder name is retained so existing recordings stay in place. Use **Reveal in Finder** or **Delete recording** to manage the saved session. Exported copies are separate.

Each WAV starts at its first accepted audio frame. Use the packet timeline to align recordings when the microphone and app start at different times.

## Development and testing

Run the automated tests and synthetic audio leakage checks from the repository root.

```sh
Scripts/check.sh test
python3 Scripts/measure-leakage.py self-test
```

[Architecture](Documentation/ARCHITECTURE.md) · [Transcription providers](Documentation/PROVIDER_GUIDE.md) · [Hardware tests](Documentation/TESTING.md) · [Known issues](Documentation/KNOWN_ISSUES.md) · [Roadmap](ROADMAP.md)

## License

Oats AI-Notepad is available under the [MIT License](LICENSE). See [dependency licenses](Documentation/DEPENDENCY_LICENSES.md) for third-party terms.
