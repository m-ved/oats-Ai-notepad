# Local Model Management Architecture

Oats AI-Notepad stores and validates all speech recognition models locally under the user's Application Support directory. Models are **never** committed to Git, **never** bundled without verified redistribution rights, and **never** downloaded or loaded automatically without explicit user selection.

---

## 1. On-Disk Storage Layout

Default location (outside the repository, created with private `0700` permissions):

```text
~/Library/Application Support/MeetingEngine/Models/
├── registry.json                      # ModelRegistry persisted metadata + SHA-256 manifests
└── <provider-id>/
    └── <model-id>/
        ├── AudioEncoder.mlmodelc/     # Example compiled Core ML assets
        ├── TextDecoder.mlmodelc/
        ├── MelSpectrogram.mlmodelc/
        ├── config.json
        ├── tokenizer.json             # Local tokenizer required for true offline use
        └── tokenizer_config.json
```

---

## 2. Metadata Model (`TranscriptionModel` & `ModelRegistry`)

Implemented in [ModelRegistry.swift](../Sources/Transcription/ModelRegistry.swift), every registered model entry records:

- **Identity:** `id`, `displayName`, `providerID`, `version`, `quantization`
- **Capabilities & sizing:** `supportedLanguages`, `storageBytes`, `recommendedMemoryBytes`, `hardwareCompatibility` (`minimumMemoryGB`, `recommendedMemoryGB`, `minimumProfile`, `requiresAppleSilicon`, `minimumMacOSVersion`)
- **Local state:** `location`, `installStatus` (`notInstalled`, `installed`, `missingFiles`, `corrupted`, `updateAvailable`), `requiredFiles`
- **Provenance & legal:** `license` (`spdxIdentifier`, `attributionRequired`, `attributionText`, `redistributionVerified`, `licenseURL`), `sourceURL`
- **Integrity:** `integrity` (`ModelIntegrityManifest` containing `"SHA-256"` digests for every file inside the model directory)

`ModelRegistry` ships a provisional reference catalog (currently WhisperKit Core ML variants) with every entry marked `.notInstalled` and `location: nil`.

---

## 3. Safe Offline Operations (`ModelManager`)

Implemented in [ModelManager.swift](../Sources/Transcription/ModelManager.swift):

1. **Offline local model import (`importLocalModel(from:descriptor:)`):**
   - Allows users in air-gapped or bandwidth-constrained environments to install models from a local folder (e.g., USB drive, local Mirror, or previously exported bundle) with zero internet access.
   - **Security guardrails — no arbitrary code execution:**
     - Rejects symlinks resolving outside the source directory.
     - Rejects executable file extensions (`.sh`, `.py`, `.dylib`, `.so`, `.app`, `.pkg`, `.dmg`, etc.).
     - Inspects file headers and rejects Mach-O binaries (`0xFEEDFACE`, `0xFEEDFACF`, `0xCAFEBABE`, etc.) and shebang (`#!`) scripts.
   - Verifies every entry in `descriptor.requiredFiles` is present.
   - Computes SHA-256 digests (`CryptoKit.SHA256`) for every regular file; if `descriptor.integrity` provides expected hashes, every mismatch aborts the import with `TranscriptionError.modelIntegrityFailed`.
   - Copies verified assets into `Models/<provider>/<model>/` and saves the manifest to `registry.json`.
2. **Validation & corruption/missing-file recovery (`validateModel(id:)`):**
   - Re-checks directory existence, required files, and SHA-256 checksums on every manifest entry.
   - Distinguishes `.missingFiles` (externally deleted or incomplete) from `.corrupted` (hash mismatch/truncated file), clearing `activeModelID` if the active model is compromised.
3. **Model switching (`selectActiveModel(id:)`):**
   - Always runs `validateModel(id:)` before activating; never silently falls back to a network download.
4. **Safe deletion (`deleteModel(id:)`):**
   - Confirms the resolved path is strictly inside `modelsRoot` before deleting files, then resets the registry entry to `.notInstalled`.
5. **Optional downloads (`downloadModel(id:offlineOnly:progress:)`):**
   - Backed by an optional `ModelDownloader` protocol (`nil` by default in Phase 0B.0).
   - Fails closed with `TranscriptionError.offlineRequired` whenever `offlineOnly == true` or no downloader is attached.


## Phase 0B.1 local folder selection

**Choose model folder** opens a native folder picker. It discovers the two reference variants by configuration, compiled bundle layout and tokenizer assets. **Load model** verifies the pinned contents before passing data to Core ML. Directory selection and application startup do not initiate model loading. Switching models unloads the previous instance. **Unload** releases the selected engine. A user can always return to audio-only operation. The development picker reads in place; installing and managing a private copy in Application Support through a production UI is Phase 0B.3.
