import SwiftUI

/// Flexible three-column native macOS layout:
/// A. Collapsible Left Sidebar (~244 pt)
/// B. Central Meeting Workspace (flexible, centered comfortable reading width)
/// C. Optional Collapsible Right Context Panel (~352 pt: Transcript or Ask AI)
/// Plus transient overlays: Command Palette (⌘K), Meeting Detection Banner, Floating Controls Pill, Toast.
struct RootWorkspaceView: View {
    @EnvironmentObject private var store: WorkspaceStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                if store.isSidebarVisible {
                    SidebarView()
                        .frame(minWidth: MELayout.sidebarMinWidth, idealWidth: MELayout.sidebarIdealWidth, maxWidth: MELayout.sidebarMaxWidth)
                    Divider().overlay(MEColors.borderSubtle)
                }

                // Central Workspace
                centralWorkspace
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Collapsible Right Context Panel (Transcript or Meeting Chat)
                if let meeting = store.selectedMeeting, store.rightPanelMode != .none {
                    Divider().overlay(MEColors.borderSubtle)
                    rightContextPanel(for: meeting)
                        .frame(minWidth: MELayout.inspectorMinWidth, idealWidth: MELayout.inspectorIdealWidth, maxWidth: MELayout.inspectorMaxWidth)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .background(MEColors.canvas)
            .animation(MEAnimations.panel(reduceMotion: reduceMotion), value: store.isSidebarVisible)
            .animation(MEAnimations.panel(reduceMotion: reduceMotion), value: store.rightPanelMode)

            // In-app Meeting Detection Suggestion Banner (top trailing — native macOS toast placement)
            if let banner = store.activeDetectionBanner {
                VStack {
                    HStack {
                        Spacer()
                        MeetingDetectionBannerView(suggestion: banner)
                            .frame(maxWidth: 620)
                    }
                    .padding(.top, MESpacing.md)
                    .padding(.trailing, MESpacing.lg)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(20)
            }

            // Compact Floating Meeting Controls Pill preview (bottom trailing)
            if store.isFloatingPillVisible {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        FloatingMeetingPillView()
                            .padding(.trailing, MESpacing.lg)
                            .padding(.bottom, MESpacing.lg)
                    }
                }
                .transition(.opacity)
                .zIndex(25)
            }

            // Subtle ephemeral feedback toast
            if let toast = store.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(METypography.metadataMedium)
                        .foregroundStyle(MEColors.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(MEColors.elevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(MEColors.borderStrong, lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 4)
                        .padding(.bottom, MESpacing.xl)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(30)
            }

            // Keyboard-first Command Palette (⌘K)
            if store.isCommandPalettePresented {
                CommandPaletteView()
                    .transition(.opacity)
                    .zIndex(40)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    withAnimation(MEAnimations.panel(reduceMotion: reduceMotion)) {
                        store.isSidebarVisible.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.leading")
                }
                .help("Toggle Sidebar")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Section("Preview appearance") {
                        ForEach(AppearancePreference.allCases) { mode in
                            Button {
                                store.settings.appearance = mode
                            } label: {
                                if store.settings.appearance == mode {
                                    Label(mode.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(mode.rawValue)
                                }
                            }
                        }
                    }
                    Section("Preview overlays & flows") {
                        Button(store.isFloatingPillVisible ? "Hide Floating Pill" : "Show Floating Pill") {
                            store.isFloatingPillVisible.toggle()
                        }
                        Button("Show Onboarding Flow") {
                            store.isOnboardingPresented = true
                        }
                        Menu("Show Detection Notification") {
                            ForEach(DetectionBannerScenario.allCases) { scenario in
                                Button(scenario.rawValue) {
                                    store.showDetectionBanner(scenario)
                                }
                            }
                        }
                    }
                } label: {
                    Label("Preview", systemImage: "slider.horizontal.3")
                }
                .help("Preview appearance, floating pill, onboarding, and notification banners")
            }
        }
        .sheet(isPresented: $store.isSettingsPresented) {
            SettingsView()
                .environmentObject(store)
                .preferredColorScheme(store.preferredColorScheme)
        }
        .sheet(isPresented: $store.isOnboardingPresented) {
            OnboardingView()
                .environmentObject(store)
                .preferredColorScheme(store.preferredColorScheme)
        }
        .frame(minWidth: MELayout.minimumWindowWidth, minHeight: MELayout.minimumWindowHeight)
    }

    @ViewBuilder
    private var centralWorkspace: some View {
        if let meeting = store.selectedMeeting {
            if meeting.status == .completed {
                CompletedMeetingView(meeting: meeting)
            } else {
                ActiveMeetingView(meeting: meeting)
            }
        } else {
            switch store.sidebarDestination {
            case .home:
                HomeView()
            case .allMeetings:
                MeetingCollectionView(
                    title: "All meetings",
                    subtitle: "\(store.meetings.count) local meetings and notes stored on this Mac",
                    symbol: "doc.text",
                    meetings: store.meetings
                )
            case .favorites:
                MeetingCollectionView(
                    title: "Favorites",
                    subtitle: "Pinned meetings and reference notes",
                    symbol: "star.fill",
                    meetings: store.meetings.filter(\.isFavorite)
                )
            case .calendar:
                CalendarWorkspaceView()
            case .askAllMeetings:
                MeetingChatView(meeting: nil, scopeAllMeetings: true, embeddedInInspector: false)
            case .folder(let folderID):
                if let folder = store.folder(for: folderID) {
                    MeetingCollectionView(
                        title: folder.name,
                        subtitle: "\(store.meetings(in: folderID).count) meetings in \(folder.name)",
                        symbol: folder.symbol,
                        folder: folder,
                        meetings: store.meetings(in: folderID)
                    )
                } else {
                    HomeView()
                }
            }
        }
    }

    @ViewBuilder
    private func rightContextPanel(for meeting: MeetingItem) -> some View {
        switch store.rightPanelMode {
        case .transcript:
            LiveTranscriptPanelView(meeting: meeting, embeddedInInspector: true)
        case .chat:
            MeetingChatView(meeting: meeting, scopeAllMeetings: false, embeddedInInspector: true)
        case .none:
            EmptyView()
        }
    }
}
