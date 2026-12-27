# User Flows — Oats AI-Notepad UI Preview

## Flow 1: Starting & Taking Notes in an Active Meeting
1. From **Home** (or via **Meeting Detection Banner** / **Menu Bar** / `⇧⌘N`), click **Start new meeting**.
2. Workspace opens **Active Meeting View** with focused editable title, metadata pills, and clean note canvas.
3. Bottom compact **Recording Bar** displays crimson dot, elapsed timer, quiet waveform, simulated audio source selector, **Pause**, and **Stop & enhance**.
4. User types rough bullets naturally; optionally clicks **Format** for headings/bullets/checklists/bold/italic/links or opens the collapsible **Live Transcript** drawer on the right.
5. Clicking **Stop & enhance** transitions cleanly through a brief `Processing` state into the **Completed Meeting** document.

## Flow 2: Reviewing, Comparing & Verifying Completed Notes
1. Open any completed meeting from **Home**, **Folders**, **Favorites**, or `⌘K`.
2. Default tab shows **Enhanced notes** with calm local-AI attribution banner, Overview, Key Discussion Points (dark ink anchor bars distinguish points grounded in user notes), Decisions, checkable Action Items, Open Questions, and Next Steps.
3. Switch tabs seamlessly between **Enhanced notes**, **My notes** (raw user notes preserved untouched & still editable), **Compare** (side-by-side human vs enhanced), and **Transcript**.
4. Click any timestamp citation pill (e.g., `03:55 · Sarah Chen`) → immediately opens the **Transcript** panel, scrolls directly to that entry, and highlights it.

## Flow 3: Multilingual & Multi-Speaker Transcript Inspection
1. Open **Transcript** (right panel or full tab).
2. Switch sample conversations via the sample dropdown (`Active 3-Speaker Sync`, `2-Speaker Design Review`, `5-Speaker Overlap & Interruptions`, `Hinglish Sprint Planning`, `Hindi Customer Interview`, `Long Client Discovery Call`).
3. Search keywords inline, toggle **Auto-scroll** / **Jump to latest**, hover any entry to **Highlight** a passage, or click a speaker name to **Rename speaker** across the entire meeting.

## Flow 4: Asking About One Meeting or Across All Meetings
1. Click the **Ask** icon in any meeting top bar (single-meeting context) or **Ask all meetings** in the sidebar.
2. Click a suggested question chip (e.g., *"What did Sarah say about the deadline?"*) or type a custom question.
3. Toggle seamlessly between `"This meeting"` and `"All meetings"` inside the drawer; click any returned source card to jump straight to the underlying transcript quote.

## Flow 5: Keyboard-First Navigation (`⌘K`)
1. Press `⌘K` anywhere to open **Command Palette**.
2. Filter instantly across 32 meetings, participants, transcript quotes, folders, and quick actions (`Start new meeting`, `Toggle Light / Dark`, `Open AI Model Manager`, `Show Floating Pill`, `Preview Onboarding`).
3. Navigate via `↑` / `↓`, execute with `Return`, dismiss with `Escape`.

## Flow 6: Managing Local Offline AI Models
1. Click the sidebar local-model badge or press `⌘,` → **AI Models**.
2. Browse **Lightweight**, **Balanced**, and **Quality** models with clear `Supported` / `Experimental` / `Planned` labels.
3. Switch active installed models, simulate downloading Whisper Large V3 Turbo with progress indicator, simulate importing a local model folder offline, inspect benchmark/path disclosures, or remove a model with confirmation.

## Flow 7: First-Launch Onboarding
1. Trigger via sidebar sparkle icon, Preview toolbar menu, or `⌘K` → *Preview first-launch onboarding*.
2. Step cleanly through 6 concise screens: Welcome → Local Privacy → Model Selection → Audio Permissions Explainer (no real OS prompts) → Before/After Sample Meeting → Enter Workspace.
