# Speaker labels: architecture

## Two independent facts per transcript line

1. **Source channel**, recorded at capture: microphone or application. Never changed by anything below. The icon beside each line always shows it.
2. **Speaker**, a separate layer: automatic turns plus the person's corrections. Removing it returns the original transcript.

The microphone channel defaults to "You". This is a channel convention, not voice identification: other people near the microphone are also labeled "You" until someone corrects the line.

```
kept recording (opt-in) -> RecordedApplicationAudio -> SpeakerDiarizationProvider -> speaker turns
                                                                                         |
transcript lines ---------------------------------> SpeakerAlignment ---> SpeakerRoster <- corrections
                                                                               |
                                                              transcript, search and exports
```

| File in `Sources/Speakers` | Role | State |
|---|---|---|
| `MeetingSpeakers.swift` | Stored layer, corrections, read model | In the app, tested |
| `SpeakerDiarization.swift` | Provider protocol, line alignment, runner | In the app, tested |
| `RecordedApplicationAudio.swift` | Reads a kept recording and maps it to meeting time across pauses | In the app, tested |
| `LocalSpeakerModels.swift` | Pinned file list and hash verification | In the app, tested |
| `SpeakerKitProvider.swift` | SpeakerKit adapter | In the app, experimental |

`Sources/UI/SpeakerFinder.swift` runs a detection for the **Find speakers** button.

## Find speakers

The button is on a saved transcript and is disabled unless that meeting's raw audio was kept. Nothing runs until it is pressed.

- The person chooses the [model folder](SPEAKERKIT_MODEL_SETUP.md) once. Every load checks all files against pinned hashes.
- They can give the number of other people on the call or leave it automatic.
- It shows progress and can be cancelled. Starting a recording or critical memory pressure cancels it too. It is unavailable during a meeting.
- A failure or cancellation changes nothing. The model is unloaded after every run.
- Recordings longer than the memory estimate allows are refused: about 91 minutes on 8 GB and about 210 on 16 GB. The estimate comes from two measurements on a 16 GB Mac and is untested on 8 GB.
- Below 12 GB of memory, the transcription model must be unloaded first.
- The result states how many lines had no matching voice. SpeakerKit can skip audio it fails to process without reporting it, and unmatched lines are the visible sign.

## Corrections

Rename, merge and per-line assignment are stored as an ordered list and replayed over the automatic turns. Undo removes the last entry, so it still works after the app is reopened. A detection run is an undoable step too: the note keeps what the run replaced, and undo removes later corrections first. When detection runs again, a new speaker takes over an old label only if at least half of the new speaker's speech overlaps the old one. Otherwise it gets a new label.

## Alignment

A line belongs to the speaker with the most overlapping time. If another speaker covers at least 25% of the line and 0.25 s, the line shows several speakers. No overlap gives "Unknown speaker". These thresholds are provisional and untuned.

Transcript lines have no word times, so one line can hold two people's words. The app labels such a line with both and does not guess where to split it. Splitting needs word timestamps, a separate transcription change.

## Repeated microphone lines

Without headphones, the microphone hears the call and the same words arrive on both channels. `TranscriptEcho.swift` finds microphone lines that are exact copies: every word played by the application, in the same order, at the same moment, in lines of at least four words, once a meeting has three of them. Any different word keeps the line, because one word can reverse a sentence. A line labeled by hand is always kept.

Copies are hidden on screen, in speaker counts and in exports. They stay in the saved transcript. **Show** brings them back for a meeting, a setting turns hiding off, and exports can include them and say when they do not. See [the validation](ECHO_FILTER_VALIDATION.md).

## Privacy

- Detection needs the raw recording, so it can only run on meetings where the person chose to keep audio. It never saves audio itself.
- Voice embeddings exist only in memory during a run. None are stored, compared across meetings or exported.
- Names come only from what someone types.
- Missing or altered models raise an error. The adapter has no download path.

## Storage

Two optional note fields: `recording`, the folder ID of a kept recording, and `speakers`. A note uses schema 3 only when one is present. Other notes stay at schema 2. **Older builds cannot open a schema 3 note.** They report it and leave the file alone. Drafts journal corrections but do not rewrite unchanged automatic turns.

## SpeakerKit specifics that matter

- Its default "exclusive" mode hides overlapping speech. The adapter turns it off.
- It logs embedding failures instead of throwing, so a partial result can look complete. The app counts unmatched lines for this reason.
- It takes the whole recording as 32-bit floats and copies it. The whole benchmark process peaked at 1,585 MB on a 62-minute recording. This is a risk on 8 GB Macs.

## Still open

- The owner's real calls, Hindi, Hinglish, two-person calls, 8 GB Macs and macOS 14.2.
- Meetings recorded before the recording link existed cannot use Find speakers.
- Attribution for the model files if they are ever bundled or downloaded by the app.
