# SpeakerKit models: what is needed and how to install them

Status on 2026-12-28: **downloaded with the owner's approval and verified on the development Mac.** The app uses them only for **Find speakers**. It never downloads them.

## Exact files

- Source: [argmaxinc/speakerkit-coreml](https://huggingface.co/argmaxinc/speakerkit-coreml) on Hugging Face, published by Argmax, no sign-in required.
- Pinned revision: `556fc52a13327837688f02289457cded017802e9`.
- Code: Argmax `argmax-oss-swift` at `a2e6e622cb6d26dda8df9f3182bd72575432e655`, the revision the app already pins for WhisperKit.

| macOS | Segmenter variant | Files | Bytes |
|---|---|---:|---:|
| 15 and later | W8A16 | 20 | 11,242,906 (11.2 MB) |
| 14.x | W32A32 | 20 | 15,468,065 (15.5 MB) |

`Sources/Speakers/LocalSpeakerModels.swift` lists every file with its size and published hash.

## Folder layout

```
LocalModels/SpeakerKit/
  speaker_segmenter/pyannote-v3/W8A16/SpeakerSegmenter.mlmodelc/   (W32A32 on macOS 14)
  speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedder.mlmodelc/
  speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedderPreprocessor.mlmodelc/
  speaker_clusterer/pyannote-v4/W32A32/PldaProjector.mlmodelc/
```

`LocalModels/` is ignored by Git. Never commit or publish the weights by accident.

## Install

List the files without contacting anything:

```bash
python3 Scripts/SpeakerProbe/install-models.py
```

Download them. Running this is the approval step. It contacts huggingface.co, checks each file against the pinned hash and keeps nothing that differs:

```bash
python3 Scripts/SpeakerProbe/install-models.py --download
```

Then run the benchmark, which denies network access to the inference process:

```bash
Scripts/SpeakerProbe/run.sh
```

## Use in the app

Open **Local models**, choose **Choose folder…** under Speaker detection, and select `LocalModels/SpeakerKit`. The app verifies all files and remembers the folder.

To install on a Mac without internet access, copy the same folder from another Mac. The probe verifies it before loading. The download was run once on the development Mac and all 20 files matched their pinned hashes.

## Licenses

| Part | License | Consequence |
|---|---|---|
| Argmax Swift code | MIT | Already in the app's notices through WhisperKit |
| Argmax Core ML conversion | CC-BY-4.0 (repository card) | Redistribution allowed with attribution and a statement of changes |
| Original segmentation model (pyannote segmentation-3.0) | MIT | Notice required |
| Original embedding model (WeSpeaker VoxCeleb ResNet34) | CC-BY-4.0 | Attribution required |
| VBx clustering method | Apache-2.0 | Notice required if code or parameters are redistributed |

These come from the repository cards and are not legal advice. Recommendation: do not bundle the weights. Let a person install them explicitly, as with Whisper models, and add model attribution to ThirdPartyNotices if the files are ever distributed. The linked SpeakerKit code is covered by the existing Argmax notice. VoxCeleb is built from public interview footage of real people, so the owner should review that before a public release.
