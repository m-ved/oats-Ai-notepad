# Design System — Oats AI-Notepad UI Preview

All design tokens live under `Sources/DesignSystem/` and use native macOS adaptive `NSColor` / SwiftUI `Color` tokens, native SF Pro typography, SF Symbols, and a strict 4 pt spacing scale.

---

## 1. Semantic Color Tokens (`MEColors.swift`)

| Token | Light Mode (Warm Paper) | Dark Mode (Warm Charcoal) | Usage |
| --- | --- | --- | --- |
| `MEColors.canvas` | `#FAF9F5` | `#151513` | Primary reading and writing canvas |
| `MEColors.sidebar` | `#F3F1EB` | `#1B1B18` | Left navigation sidebar and settings list |
| `MEColors.panel` | `#F7F5EF` | `#191916` | Collapsible right context panel (Transcript / Ask) |
| `MEColors.elevated` | `#FFFFFF` | `#21211E` | Command palette, floating pill, popovers, grouped settings surfaces |
| `MEColors.subtleSurface` | `#EEECE4` | `#252521` | Inactive pills, search input wells, secondary backgrounds |
| `MEColors.hover` | `#E9E6DC` | `#2C2C27` | Subtle hover highlight on rows and icon buttons |
| `MEColors.selected` | `#E2EAE3` | `#223027` | Selected sidebar and command palette items |
| `MEColors.textPrimary` | `#1C1B18` (~15.7:1) | `#F2F0E8` (~14.8:1) | Primary headings, body copy, titles |
| `MEColors.textSecondary` | `#5E5B53` (~6.5:1) | `#A9A59B` (~6.8:1) | Previews, subtitles, metadata labels |
| `MEColors.textTertiary` | `#8A867C` | `#76726A` | Timestamps, section micro-labels, keyboard hints |
| `MEColors.borderSubtle` | `rgba(28,27,24,0.08)` | `rgba(255,255,250,0.08)` | Hairline dividers and surface edges |
| `MEColors.borderStrong` | `rgba(28,27,24,0.15)` | `rgba(255,255,250,0.15)` | Floating panels, active controls, command palette frame |
| `MEColors.accent` | `#2E6B47` (Forest Sage) | `#63AD7F` (Luminous Sage) | Primary actions, active toggles, citations, local status dot |
| `MEColors.aiSurface` | `#F2F6F2` | `#1B241E` | Visually distinguishes local AI-enhanced content from human notes |
| `MEColors.aiBorder` | `rgba(46,107,71,0.22)` | `rgba(99,173,127,0.28)` | Subtle frame for AI synthesis and source citation blocks |
| `MEColors.recording` | `#C93B32` | `#E65C52` | Recording indicator and Stop action (restrained crimson) |
| `MEColors.warning` | `#9F6413` | `#E0A045` | Paused state, overlap tag, warning banners |

### Speaker Palette
Six restrained editorial accents (`Forest Sage`, `Slate Blue`, `Terracotta`, `Muted Plum`, `Warm Ochre`, `Deep Teal`) adapt automatically between Light and Dark modes for participant avatars, folder icons, and transcript speaker labels.

---

## 2. Typography Scale (`METypography.swift`)

Uses native macOS SF Pro Display / SF Pro Text / SF Mono:

- **Meeting Title:** `30 pt Semibold` (`meetingTitle`)
- **Page / Onboarding Title:** `26 pt Semibold` (`pageTitle`)
- **Section Heading:** `19 pt Semibold` (`sectionHeading`)
- **Subheading:** `15 pt Semibold` (`subheading`)
- **Editor Body:** `15.5 pt Regular` (`editorBody`, `+6 pt` line spacing)
- **Transcript Body:** `14 pt Regular` (`transcriptBody`, `+4 pt` line spacing)
- **Sidebar Text:** `13.5 pt Regular / Medium` (`sidebarItem` / `sidebarItemSelected`)
- **Metadata & Captions:** `12 pt Regular / Medium`, `11 pt Medium` (`micro`)
- **Timestamps & Shortcuts:** `SF Mono 11.5–13 pt Medium` with `.monospacedDigit()`

---

## 3. Spacing, Radii & Layout Grid (`MESpacing.swift`)

- **Spacing Scale:** `4, 8, 12, 16, 20, 24, 32, 40, 48 pt` (`xxs` through `huge`).
- **Corner Radii:** `5` (micro badges), `8` (buttons/rows), `10` (grouped surfaces), `14` (modals/palette), `999` (pills).
- **Layout Dimensions:**
  - Left Sidebar: `224–276 pt` (ideal `244 pt`, collapsible)
  - Right Context Panel: `310–420 pt` (ideal `352 pt`, collapsible)
  - Comfortable Editor Column: max `740 pt` centered
  - Home Editorial Column: max `860 pt` centered
  - Minimum Window Size: `980 × 640 pt` (tested for `1280×800`, `1440×900`, `1512×982`, `1728×1117`).

---

## 4. Brand Mark & Iconography

- **`MEBrandMark`:** Drawn in native SwiftUI `Canvas` — a rounded forest-sage emblem combining three quiet editorial note lines on the left with three harmonic audio wave bars on the right. No generic microphones, no sparkle tropes, no reused third-party marks.
- **Icons:** Exclusively native SF Symbols with consistent optical sizing (`11–15 pt`). Zero emoji used as UI chrome.
