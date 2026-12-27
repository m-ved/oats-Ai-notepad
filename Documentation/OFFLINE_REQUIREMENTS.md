# Offline operation and verification

Audio capture, model validation, transcription and export run locally. An explicit model folder selection and Load action are required. Audio-only use needs no model. End users do not need accounts, tokens, a Python environment, or an inference service. SwiftPM may fetch the locked development dependencies when preparing an uncached build.

## WhisperKit 1.2.0

Oats AI-Notepad resolves the selected Core ML folder and a colocated or sibling tokenizer folder, then checks the supported bundle contents and vocabulary digests before loading. The provider calls the local-folder overload of `AutoTokenizerWrapper.from` and supplies an explicitly empty Hub token. That overload uses local configuration files. It constructs a WhisperKit instance with an explicit local model folder and automatic download, warm-up and loading disabled. The provider injects the local tokenizer, then explicitly prewarms and loads the models. The SDK's tokenizer fallback is guarded by `tokenizer == nil`. Missing assets or invalid fingerprints produce local errors. The model folder and tokenizer choices never depend on a previously populated Hugging Face cache. [Local tokenizer overload](https://github.com/argmaxinc/argmax-oss-swift/blob/v1.2.0/Sources/ArgmaxCore/AutoTokenizerWrapper.swift) · [Local configuration parser](https://github.com/argmaxinc/argmax-oss-swift/blob/v1.2.0/Sources/ArgmaxCore/External/Hub/Hub.swift) · [WhisperKit model setup](https://github.com/argmaxinc/argmax-oss-swift/blob/v1.2.0/Sources/WhisperKit/Core/WhisperKit.swift)

## Repeating the runtime check

Run `Scripts/check.sh build` to prepare the locked development dependencies. Then run:

```sh
Scripts/benchmark-offline.zsh /path/to/local-model-root
```

The script synthesizes nonpersonal speech with installed macOS voices, builds the same app sources with a developer-only entry point, and signs that separate Release executable with App Sandbox. The benchmark has read-only file exceptions for the selected model root and generated fixtures; its entitlements omit network client and server access. The shipping executable keeps its usual entry point and signing. The host's network interfaces, caches and recording permissions stay under user control. [Apple App Sandbox network entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.network.client)

Each model runs in a separate process. The harness requires a container home, sets four cache environment variables to a new empty directory and checks the directory again after inference. A direct loopback TCP connect must fail with a sandbox permission error. A process-level URLProtocol counts and rejects HTTP(S) requests in URL loading sessions that consult the registered protocol; a deliberate local control request must be observed before counters reset. The benchmark fails on any observed provider HTTP request. The kernel denial protects outbound TCP even for paths that bypass the HTTP observer. The check does not enumerate every DNS lookup or delegated operating-system service call. It cannot establish that every system component made zero attempted connections.

See [the measured runs and remaining limits](BENCHMARKS.md). Device permission changes, AirPods routing and 30/60-minute production capture remain separate operator tests.
