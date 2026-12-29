# Phase 0D · Local durability and recovery

## Decision

Keep the existing versioned JSON meeting documents. Add a per-meeting recovery journal, stable segment identifiers and same-volume moves for trash. Existing notes open in place. An edited legacy note upgrades to the existing schema 2. Recovery envelopes have their own version. See [the disk and replay protocol](CRASH_RECOVERY.md).

The optimized storage probe opened 1,000 meetings containing 100,000 retained segments in **971 ms**. It added about **49 MB** to the helper's measured footprint. This supports the current design for modest archives while identifying an actual cost: startup still decodes the entire history. A future index or lazy transcript loading can address that cost without migrating the canonical notes now. A production-scale search or multi-writer requirement would justify revisiting SQLite.

## Build and automated verification

Device: Apple M2 Pro, 16 GiB, macOS 27.2.1, Xcode 27.3. Production checkpoints: `9078c8b` (recovery storage), `b949388` (integration) and `09dd0cf` (keyboard routing and failed-quit presentation).

| Check | Result |
|---|---|
| Clean source export of 09dd0cf | Shared-scheme Release build passed. lipo reported arm64; Mach-O minimum macOS 14.2, SDK 27.3. Copied app passed strict signature verification. |
| Clean hosted Debug XCTest | 79 tests passed, zero failures, 23.69 s. |
| Full working-tree hosted Debug XCTest | 82 tests passed, zero failures, 23.72 s. Includes three existing independent benchmark tests. |
| Original regressions | Existing capture, timestamps, recognition, failure isolation, legacy-note and export tests passed. |
| Forced application termination | An isolated Oats AI-Notepad XCTest host displayed the production editor, checkpointed an unsaved Hindi/Hinglish draft and sent SIGKILL to itself before the 450 ms debounce. The structured Xcode result confirmed signal kill. A fresh app host recovered the exact pending title/body once, with transcript retention off, and verified a clean subsequent reopen. |
| Shell crash probes | Both the SIGKILL and SIGABRT processes died during replacement, after the new staging file was synchronized and before rename. Separate processes recovered the checkpointed Unicode note and exactly one consented final segment. |
| Incremental retention | A ring-backed synthetic session produced on-disk segments before stop only when retention was enabled. Switching the selected editor did not change ownership. Both retention choices ran with raw audio off. |
| Rapid transitions | Five synthetic meetings each exercised duplicate start, pause, resume and duplicate stop. All five reopened without a pending journal or a retained transcript. |
| Corruption and partial writes | Good records stayed readable. A partially damaged journal yielded its valid data, with the original preserved until permanent deletion. Replay after an already committed document did not duplicate segment IDs. |
| Storage failures | A read-only library prevented quit and kept the draft pending, then saved after permissions were restored. Injecting ENOSPC immediately before replacement preserved the previous file. |
| Native dialogs | Real AppKit save and folder sheets were shown and cancelled against temporary directories. A modal save test returned an affirmative AppKit result and verified the exported UTF-8 bytes. This did not automate clicking the system-owned Save button. |
| Trash and migration | Delete, relaunch, restore, protected live documents and permanent purge passed. Schema-1 notes and their existing favorites and bodies survived migration. |

The initial build in the Documents workspace encountered an Xcode build-database I/O error. Both final runs used isolated source/build directories and cached pinned dependencies. Directly calling the remote save panel's `ok:` is unsupported on this OS. The accepted-result test now drives the modal return value while the real panel is open. The normal application path still waits for a user selection.

## Measurements

All measurements used synthetic data on the Mac identified above. MB denotes decimal megabytes. These are single-device samples, without model loading or physical capture.

| Method | Result |
|---|---|
| Release `swiftc -O` storage-only helper, fresh process, 1,000 meetings × 100 final segments, recently generated files | Load 970.6 ms. Process physical footprint 1.7 → 51.1 MB. |
| Same Release corpus, 100 synchronous note checkpoints inheriting the stored transcript | Median 0.27 ms, p95 0.35 ms. |
| Same Release helper, 100 serialized final-segment writes with sync and rename | 26.8 ms total. |
| Clean Debug hosted XCTest, 1,000 short notes, 100 edits through the production store | Load 41.0 ms. Edit median 0.45 ms, p95 0.67 ms, maximum 0.94 ms. |
| Clean Debug host, three-second idle samples after a 350 ms settle, blank window then 250-note production dashboard | Process CPU 0.39% → 0.40% of one core. Physical footprint 86.3 → 91.3 MB. |

The UI comparison includes XCTest and window-host costs. Its CPU difference is within short-sample noise. It does not establish sustained Release capture performance or an 8 GB device limit. No new idle polling timer was added.

## Reproduce

From the production repository, point `MEETINGENGINE_PACKAGE_CACHE` to a populated cache matching Package.resolved. These commands use an isolated clean checkout and standard scheme:

```zsh
export MEETINGENGINE_PACKAGE_CACHE="$PWD/DerivedData/SourcePackages"
work=$(mktemp -d)
git archive HEAD Sources Tests Resources Scripts MeetingEngine.xcodeproj | tar -x -C "$work"
(
  cd "$work"
  export MEETINGENGINE_BUILD_DIR="$work/build"
  Scripts/check.sh build
  Scripts/check.sh test
)
Scripts/check-recovery.zsh --profile
Scripts/check-host-recovery.zsh
```

Launch the verified Release app from the production project root:

```zsh
open "DerivedData/Phase0D-Validated/Oats AI-Notepad.app"
```

## Review boundary

Physical audio capture, real transcription accuracy, actual power loss, cold-boot filesystem durability, 8 GB hardware and execution on macOS 14.2 remain unrun. Drafts rejected by a full disk can only be retained in memory until a write succeeds. The archive currently loads retained transcripts into memory and has no concurrent-process editing protocol. The next milestone is founder review of the production workflow and recovery UX, followed by a decision on large-library indexing or hardware acceptance. Public publication remains deferred.
