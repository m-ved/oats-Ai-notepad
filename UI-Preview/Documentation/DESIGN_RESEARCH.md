# Design Research — Oats AI-Notepad UI Preview

This document synthesizes publicly available product research on **Granola AI** (primary reference) alongside five secondary macOS craft benchmarks (**Apple Notes**, **Raycast**, **Linear**, **Notion Calendar**, **Things 3**, and **ChatGPT macOS**) to establish an original, coherent visual and interaction direction for Oats AI-Notepad.

---

## 1. Primary Reference: Granola AI (macOS Desktop Experience)

### Why Granola Feels Simple Despite Rich Capability
1. **Note-first, not transcript-first:** During a call, the user looks at a calm editorial notepad rather than a noisy live caption stream or engineering telemetry dashboard. Typing rough fragments keeps the user present in the conversation.
2. **Co-creation over replacement:** User-authored notes ("My notes") are treated as sovereign content that is never silently overwritten. AI synthesis ("Enhanced notes") expands fragments into clear sections while visually anchoring human-written thoughts and linking synthesized claims back to exact transcript timestamps via hover/click inspection.
3. **"Selling the absence" of friction:** No cloud bot joining Zoom/Meet/Teams, no mandatory heavy ribbon, minimal window chrome, and calm pill-shaped metadata tags keep cognitive load remarkably low.
4. **Warm editorial craft:** Warm paper tones, generous whitespace, calm editorial chronological lists (grouped by Today / Yesterday / Previous 7 days / Earlier this month), and unobtrusive floating/ambient controls make back-to-back calls feel humane rather than clinical.
5. **Contextual meeting intelligence:** "Ask" chat is integrated into the meeting workspace (both single-meeting and across-meetings) with clickable transcript citations rather than feeling like a disconnected generic chatbot.

### Deliberate Originality & Differentiation for Oats AI-Notepad
- MeetingEngine copies **zero** Granola source code, logos, typography files, olive-yellow brand colors, or illustrations.
- MeetingEngine introduces a **100% offline, open-source macOS identity**: warm-paper light mode paired with warm-charcoal precision dark mode, an original **forest-sage** accent (`#2E6B47` light / `#63AD7F` dark), native **SF Pro** typography, an original vector emblem (`MEBrandMark` combining editorial page lines with three quiet acoustic rhythm strokes), and a **first-class local AI Model Manager** with plain-language Lightweight / Balanced / Quality tiers and offline local import.

---

## 2. Secondary Reference Synthesis

| Reference App | Principles Adopted for Oats AI-Notepad | What We Intentionally Avoided |
| --- | --- | --- |
| **Apple Notes** | Effortless native SF Pro writing feel, distraction-free central reading column (~740 pt), calm collapsible sidebar, progressive formatting bar | Over-minimal folder metadata or lacking structured meeting summaries |
| **Raycast** | Instant `⌘K` keyboard-first Command Palette, fuzzy matching across entities and quick actions, monospaced shortcut chips (`⌘K`, `⌘N`, `Esc`), arrow + Return flow | Heavy dark-only developer styling everywhere |
| **Linear** | Precision dark mode luminance hierarchy (`#151513` → `#1B1B18` → `#21211E`), hairline 8% borders, crisp hover transitions, grouped settings sidebar | Dense issue-tracker tables and developer IDE chrome |
| **Notion Calendar** | Clean time-block agenda rows, subtle platform indicators (Meet / Zoom / Teams), zero grid clutter | Building a full calendar editing suite |
| **Things 3** | Intentional structural whitespace, breathing room around editorial lists, gentle checkable action items | Playful blue consumer accents that clash with warm editorial paper |
| **ChatGPT macOS** | Native floating input responsiveness, clean conversation history, grounded citation cards | Detaching AI chat into a generic standalone chatbot window |

---

## 3. Unified Design Direction ("Warm Editorial Native")

Every screen in `MeetingEngine-UI` obeys one cohesive philosophy: **a refined native macOS notebook that happens to run private local AI behind the scenes.** Technical metrics (sample rates, ring occupancy, Core Audio backends, quantization math) stay out of the main writing experience and live behind progressive disclosure in Advanced Settings and Model Manager disclosures.
