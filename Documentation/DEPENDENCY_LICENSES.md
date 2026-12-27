# Dependency & Model License Audit

MeetingEngine is being prepared as an open-source macOS application. **No final project open-source license has been selected or applied yet** — license choice remains pending explicit discussion with the project owner.

## Current app and development packages

| Component | Phase 0B.1 use | Attribution |
| --- | --- | --- |
| Apple platform frameworks | System frameworks including Core ML, Accelerate and Core Audio | Supplied by macOS and its SDK. |
| Argmax OSS Swift 1.2.0 | SPM resolves revision `a2e6e622cb6d26dda8df9f3182bd72575432e655`. The app links the WhisperKit product and its ArgmaxCore dependency. | Retain the MIT copyright and permission notice. ArgmaxCore incorporates modified Apache-2.0 code from Hugging Face's swift-transformers. Preserve Argmax's NOTICES, which includes the Hugging Face attribution, modification notice and Apache license text. [MIT](https://github.com/argmaxinc/argmax-oss-swift/blob/v1.2.0/LICENSE) · [NOTICES](https://github.com/argmaxinc/argmax-oss-swift/blob/v1.2.0/NOTICES) |
| swift-argument-parser 1.8.2 | SwiftPM resolves this for Argmax CLI development products. WhisperKit and ArgmaxCore do not depend on the CLI target. | [Upstream license](https://github.com/apple/swift-argument-parser/blob/1.8.2/LICENSE.txt) |
| User-selected model and tokenizer files | Large V3 Turbo and Small multilingual, read in place from local storage | The Argmax Core ML conversion card declares MIT. The OpenAI Hugging Face repositories that supply separate tokenizer assets declare Apache-2.0 for Small and MIT for Turbo. Check the origin and terms of the exact files before redistribution. The app and repository contain no weights or tokenizer data. [Core ML card](https://huggingface.co/argmaxinc/whisperkit-coreml) · [Small](https://huggingface.co/openai/whisper-small) · [Turbo](https://huggingface.co/openai/whisper-large-v3-turbo) |

The app bundles the upstream MIT license and NOTICES together in `ThirdPartyNotices.txt`. Each SPM pin is recorded in the shared Xcode workspace lockfile.

## Future providers and model weights

All entries below reflect publicly documented upstream licenses verified during Phase 0B.0 research and must be re-verified against exact release tags/model cards before adding each provider in future milestones.

| Provider / Framework | Upstream Repository | Code License | Associated Model Weights & License | Redistribution & Attribution Notes |
| --- | --- | --- | --- | --- |
| **FluidAudio (NVIDIA Parakeet TDT)** | `FluidAudio` Swift SDK + Hugging Face NVIDIA NeMo/Parakeet checkpoints | **Apache-2.0** (SDK) | NVIDIA Parakeet TDT weights: **CC-BY-4.0** (verify exact checkpoint card) | Commercial & open-source use allowed with attribution; CC-BY-4.0 attribution text must be surfaced in `ModelLicenseInfo`. |
| **Qwen3-ASR (MLX Swift)** | `mlx-swift` + Swift ASR adapters (`mlx-swift-asr` / `qwen3-asr-swift`) | **MIT** / **Apache-2.0** | Alibaba Tongyi Qwen3-ASR weights: **Apache-2.0** | Permissive; verify exact Swift package and quantized checkpoint license cards before adding. |
| **whisper.cpp** | `https://github.com/ggml-org/whisper.cpp` | **MIT** | OpenAI Whisper GGML/GGUF weights: **MIT** | Permissive; retain MIT notices. |
| **Moonshine** | Useful Sensors / Moonshine AI | **MIT** (core runtime & English / streaming models) | **MIXED:** English & modern streaming models are **MIT**; several legacy non-streaming multilingual checkpoints use the restrictive/non-commercial **Moonshine Community License** | **Mandatory gate:** Only allow MIT-licensed Moonshine checkpoints in the default catalog; flag or exclude Community-License checkpoints unless explicitly reviewed. |

---

## 3. Compliance Rules for Contributors

1. Never add a copyleft, source-available, or non-commercial dependency without explicit maintainer review and license compatibility sign-off.
2. Every `TranscriptionModel` entry in `ModelRegistry` must specify `license.spdxIdentifier`, `attributionRequired`, `attributionText`, `redistributionVerified`, and `licenseURL`.
3. Never commit model weights, proprietary SDKs, or undocumented third-party binaries into Git.
4. Keep `ModelManager` security rules active: imported models are treated strictly as inert data files — never execute code from imported model bundles.
