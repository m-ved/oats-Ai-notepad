import SwiftUI

/// Screen 12 — Compact Floating Meeting Control Pill.
/// Supports all 7 visual states (Idle, Meeting Detected, Recording, Paused, Processing,
/// Completed, Error) plus compact & expanded layouts, strictly simulated in memory.
struct FloatingMeetingPillView: View {
    @EnvironmentObject private var store: WorkspaceStore
    @State private var showStateSwitcher = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .trailing, spacing: MESpacing.xs) {
            if showStateSwitcher {
                previewStateStrip
                    .transition(.opacity)
            }

            VStack(alignment: .leading, spacing: MESpacing.sm) {
                compactRow
                if store.isFloatingPillExpanded {
                    Divider().overlay(MEColors.borderSubtle)
                    expandedControls
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: store.isFloatingPillExpanded ? MERadius.lg : MERadius.pill, style: .continuous))
            .background(MEColors.elevated.opacity(0.85), in: RoundedRectangle(cornerRadius: store.isFloatingPillExpanded ? MERadius.lg : MERadius.pill, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: store.isFloatingPillExpanded ? MERadius.lg : MERadius.pill, style: .continuous)
                    .strokeBorder(MEColors.borderStrong, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 16, y: 6)
        }
        .frame(maxWidth: store.isFloatingPillExpanded ? 360 : 340)
    }

    private var compactRow: some View {
        HStack(spacing: 10) {
            statusIndicator

            VStack(alignment: .leading, spacing: 1) {
                Text(primaryTitle)
                    .font(METypography.metadataMedium)
                    .foregroundStyle(MEColors.textPrimary)
                    .lineLimit(1)
                if store.recordingPhase == .recording || store.recordingPhase == .paused {
                    Text(store.formattedElapsedRecording)
                        .font(METypography.monoTimestamp)
                        .foregroundStyle(MEColors.textSecondary)
                        .monospacedDigit()
                } else {
                    Text(secondarySubtitle)
                        .font(METypography.micro)
                        .foregroundStyle(MEColors.textTertiary)
                        .lineLimit(1)
                }
            }

            if store.recordingPhase == .recording {
                MECompactWaveform(
                    levels: Array(store.simulatedWaveformLevels.prefix(5)),
                    isActive: true,
                    color: MEColors.recording,
                    barWidth: 2,
                    maxHeight: 14
                )
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                if store.recordingPhase == .recording {
                    MEIconButton(systemImage: "pause.fill", helpText: "Pause simulated recording") {
                        store.pauseSimulatedRecording()
                    }
                    MEIconButton(systemImage: "stop.fill", helpText: "Stop simulated recording", tint: MEColors.recording) {
                        store.stopSimulatedRecording()
                    }
                } else if store.recordingPhase == .paused {
                    MEIconButton(systemImage: "play.fill", helpText: "Resume simulated recording", tint: MEColors.accent) {
                        store.resumeSimulatedRecording()
                    }
                    MEIconButton(systemImage: "stop.fill", helpText: "Stop simulated recording", tint: MEColors.recording) {
                        store.stopSimulatedRecording()
                    }
                } else if store.recordingPhase == .detected || store.recordingPhase == .idle {
                    MEIconButton(systemImage: "record.circle", helpText: "Start simulated meeting", tint: MEColors.accent) {
                        store.startSimulatedRecording(for: MockMeetingsCatalog.activeMeetingID)
                    }
                }

                MEIconButton(
                    systemImage: store.isFloatingPillExpanded ? "chevron.down" : "chevron.up",
                    helpText: store.isFloatingPillExpanded ? "Collapse pill" : "Expand pill"
                ) {
                    withAnimation(MEAnimations.quick(reduceMotion: reduceMotion)) {
                        store.isFloatingPillExpanded.toggle()
                    }
                }
            }
        }
    }

    private var expandedControls: some View {
        VStack(alignment: .leading, spacing: MESpacing.sm) {
            HStack {
                Text(store.activeRecordingMeeting?.title ?? "Product & Inference Sync")
                    .font(METypography.controlLabel)
                    .foregroundStyle(MEColors.textPrimary)
                    .lineLimit(1)
                Spacer()
                MELocalStatusBadge(modelName: "Local", compact: true)
            }

            HStack(spacing: MESpacing.xs) {
                MESecondaryButton(title: "Open notes", systemImage: "doc.text") {
                    store.openMeeting(store.activeRecordingMeetingID ?? MockMeetingsCatalog.activeMeetingID)
                }
                MESecondaryButton(title: "States", systemImage: "slider.horizontal.3") {
                    withAnimation(MEAnimations.quick(reduceMotion: reduceMotion)) {
                        showStateSwitcher.toggle()
                    }
                }
                Spacer()
                Button("Hide") {
                    store.isFloatingPillVisible = false
                }
                .buttonStyle(.plain)
                .font(METypography.micro)
                .foregroundStyle(MEColors.textTertiary)
            }
        }
    }

    private var previewStateStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(RecordingLifecyclePhase.allCases) { phase in
                    Button {
                        store.recordingPhase = phase
                    } label: {
                        Text(phase.rawValue)
                            .font(METypography.micro)
                            .foregroundStyle(store.recordingPhase == phase ? MEColors.accentOnFill : MEColors.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(store.recordingPhase == phase ? MEColors.accent : MEColors.elevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(MEColors.borderSubtle, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(4)
        .background(MEColors.panel.opacity(0.95), in: Capsule())
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch store.recordingPhase {
        case .idle:
            Circle().fill(MEColors.textTertiary).frame(width: 8, height: 8)
        case .detected:
            Circle().fill(MEColors.info).frame(width: 8, height: 8)
        case .recording:
            Circle().fill(MEColors.recording).frame(width: 8, height: 8)
        case .paused:
            Circle().fill(MEColors.warning).frame(width: 8, height: 8)
        case .processing:
            ProgressView().controlSize(.mini)
        case .completed:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(MEColors.accent)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(MEColors.recording)
        }
    }

    private var primaryTitle: String {
        switch store.recordingPhase {
        case .idle: return "Ready locally"
        case .detected: return "Design review detected"
        case .recording: return "Recording locally"
        case .paused: return "Recording paused"
        case .processing: return "Enhancing notes…"
        case .completed: return "Notes ready"
        case .error: return "Audio route interrupted"
        }
    }

    private var secondarySubtitle: String {
        switch store.recordingPhase {
        case .idle: return "Click record to start"
        case .detected: return "Google Meet · Take notes?"
        case .recording, .paused: return store.formattedElapsedRecording
        case .processing: return "On-device synthesis"
        case .completed: return "Open enhanced summary"
        case .error: return "Simulated AirPods disconnect"
        }
    }
}
