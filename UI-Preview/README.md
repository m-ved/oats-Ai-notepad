# Oats AI-Notepad UI Preview

An isolated native macOS SwiftUI frontend prototype exploring the future production UI/UX of **Oats AI-Notepad** — an open-source, 100% offline-first AI meeting assistant for Apple Silicon Macs.

- **Bundle Identifier:** `local.meetingengine.uipreview`
- **Target:** Apple Silicon (`arm64`), macOS 14.2+, zero third-party dependencies, zero permissions requested
- **Isolation:** Completely separate project, DerivedData, and in-memory mock data — leaves the sibling `MeetingEngine/` production repository untouched.

## Build & Run (Isolated)

```sh
Scripts/check.sh debug
open "DerivedData/Build/Products/Debug/Oats AI-Notepad UI Preview.app"
Scripts/check.sh test
```

You can also open specific preview scenarios via launch arguments (for example `--screen completed --dark`, `--screen active`, `--screen models`, `--screen onboarding`, `--screen palette`, `--screen pill`, `--screen chat`, `--screen transcript`).

## Documentation
- [Design Research](Documentation/DESIGN_RESEARCH.md)
- [Design System](Documentation/DESIGN_SYSTEM.md)
- [Information Architecture](Documentation/INFORMATION_ARCHITECTURE.md)
- [User Flows](Documentation/USER_FLOWS.md)
- [Component Library](Documentation/COMPONENT_LIBRARY.md)
- [Interaction Design](Documentation/INTERACTION_DESIGN.md)
- [Future Integration Plan](Documentation/FUTURE_INTEGRATION.md)
- [Accessibility](Documentation/ACCESSIBILITY.md)
- [Screen Inventory](Documentation/SCREEN_INVENTORY.md)
