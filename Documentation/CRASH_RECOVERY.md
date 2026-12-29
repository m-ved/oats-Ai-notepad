# Meeting recovery on this Mac

Manual notes are saved independently of recording consent. A title, body, favorite or collection change first writes a local draft checkpoint. After 450 ms without another edit, the library writes the canonical document. Navigation and quit also flush. When a write fails the draft stays in memory, other notes still save, the window names the affected note and quitting is cancelled if a retry still fails. A successful subsequent save clears the pending edit.

## After an interruption

1. Open Oats AI-Notepad. If there is interrupted library work, the app opens **Recovery**. Reviewing the list never starts capture.
2. Choose **Restore** beside a meeting. The app writes the recovered note, including any consented final segments, before retiring the journal. The restored item returns to the library under its original ID.
3. If files are damaged, examine the storage message. Readable material can still be restored. Recovering a partially damaged journal preserves its original files in the local library for inspection. A wholly unreadable journal remains on disk.
4. To undo a normal deletion, open **Recently deleted** and choose **Restore**. **Delete permanently** requires confirmation. There is no automatic expiration. Exported files and separate opted-in audio recordings have independent lifecycles.

## Disk protocol

The existing Application Support subdirectory is `MeetingEngine/Notes`. Canonical notes are schema-2 JSON, or schema 3 when they carry a recording link or speaker labels. Schema-1 notes migrate when edited. A single rename moves a document into or out of `Recently Deleted/` on the same volume. An existing destination prevents a move from overwriting another document.

`Recovery-v1/<meeting UUID>/` contains the following records:

| Record | Purpose |
|---|---|
| `draft.json` | Versioned envelope with the latest accepted manual changes. An unchanged historical transcript is inherited from the canonical note, so typing does not rewrite its full transcript into the draft. Unchanged automatic speaker turns are inherited the same way. Speaker corrections are always included. |
| `start.json` | Captures the initial note identity and metadata at an accepted capture start. An interrupted audio-only meeting can be surfaced with its manual notes. |
| `<segment UUID>.segment` | One final segment from an explicitly retained session. Later revisions replace that segment. Decoder partial hypotheses do not enter the journal. |

Each writer stages a unique hidden sibling, synchronizes and closes it, renames over the destination, then requests a parent-directory sync. Replay ignores staging files. Draft checkpoints and canonical note commits are serialized on the main actor. Incremental transcript writes run on a separate serial queue outside the audio callback and capture worker. Finalization drains that queue before retiring the journal. Normal completion uses the authoritative final timeline. Replay merges by stable segment UUID and revision and orders by source time. A crash after document replacement and before journal removal can safely replay the same records.

The startup scan reads notes and journals. It holds interrupted items out of the regular library until recovery. Unknown canonical schemas and unreadable originals are preserved. The user can defer recovery and quit. The app does not automatically start recording, load a model, export content or enable transcript retention during recovery.

## Durability boundary

A completed synchronized checkpoint survives ordinary process loss. An interrupted replacement can recover the last completed checkpoint. The part of an edit that never reached disk, pending decoder output, and writes rejected by permissions or a full disk cannot be recovered from storage. Device caches, filesystem damage and abrupt power loss can defeat even synchronized writes. This format provides neither multi-process editing nor forensic secure erasure. No real power-loss test was performed.

Run `Scripts/check-recovery.zsh` for the isolated abrupt-exit probes. The script builds a Release-mode helper from the production disk and replay sources, interrupts replacement with SIGKILL and SIGABRT, and verifies Unicode text and transcript identity in fresh processes. Hosted XCTest covers the app/store integration, including per-session retention and quit cancellation.

Run `Scripts/check-host-recovery.zsh` to test abrupt termination of the application process itself. The harness installs a probe only in a disposable XCTest target. It checks the signal in the structured Xcode result, then launches a fresh host and verifies the pending note. The intentional first-host death is expected; the script reports success only after recovery passes.
