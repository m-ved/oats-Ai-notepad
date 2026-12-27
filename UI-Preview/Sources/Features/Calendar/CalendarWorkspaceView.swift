import SwiftUI

/// Screen 07 — Optional Calendar Agenda View (Notion Calendar-inspired minimalism).
/// Uses purely synthetic calendar data — never accesses EventKit or user calendars.
struct CalendarWorkspaceView: View {
    @EnvironmentObject private var store: WorkspaceStore
    @State private var showPastEvents = true

    private var groupedDays: [(day: String, events: [CalendarEventItem])] {
        let days = ["Today", "Tomorrow", "Friday"]
        return days.compactMap { day in
            let matches = store.calendarEvents.filter { event in
                event.daySection == day && (showPastEvents || !event.isPast)
            }
            return matches.isEmpty ? nil : (day, matches)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MESpacing.xl) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SCHEDULE (PREVIEW)")
                            .font(METypography.sidebarSection)
                            .foregroundStyle(MEColors.textTertiary)
                            .tracking(0.6)
                        Text("Calendar")
                            .font(METypography.meetingTitle)
                            .foregroundStyle(MEColors.textPrimary)
                    }
                    Spacer()
                    Toggle("Show completed", isOn: $showPastEvents)
                        .toggleStyle(.switch)
                        .tint(MEColors.accent)
                        .controlSize(.small)
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                }

                HStack(spacing: MESpacing.xs) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(MEColors.textTertiary)
                    Text("Synthetic schedule preview — calendar permissions are not requested in this UI prototype.")
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                }

                VStack(alignment: .leading, spacing: MESpacing.xl) {
                    ForEach(groupedDays, id: \.day) { section in
                        VStack(alignment: .leading, spacing: MESpacing.xs) {
                            Text(section.day.uppercased())
                                .font(METypography.sidebarSection)
                                .foregroundStyle(MEColors.textTertiary)
                                .tracking(0.6)
                                .padding(.horizontal, MESpacing.xs)

                            VStack(spacing: 0) {
                                ForEach(Array(section.events.enumerated()), id: \.element.id) { idx, event in
                                    calendarRow(event)
                                    if idx < section.events.count - 1 {
                                        Divider().overlay(MEColors.borderSubtle).padding(.leading, 96)
                                    }
                                }
                            }
                            .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: MERadius.md, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))
                        }
                    }
                }
            }
            .frame(maxWidth: MELayout.homeReadableMaxWidth, alignment: .leading)
            .padding(.horizontal, MESpacing.xxl)
            .padding(.vertical, MESpacing.xl)
            .frame(maxWidth: .infinity)
        }
        .background(MEColors.canvas)
    }

    private func calendarRow(_ event: CalendarEventItem) -> some View {
        HStack(alignment: .center, spacing: MESpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(event.startTimeLabel)
                    .font(METypography.monoTimestamp)
                    .foregroundStyle(event.isNow ? MEColors.accent : MEColors.textPrimary)
                Text("\(event.durationMinutes) min")
                    .font(METypography.micro)
                    .foregroundStyle(MEColors.textTertiary)
            }
            .frame(width: 72, alignment: .leading)

            RoundedRectangle(cornerRadius: 2)
                .fill(event.isNow ? MEColors.accent : (event.isPast ? MEColors.textTertiary.opacity(0.35) : MEColors.info.opacity(0.65)))
                .frame(width: 3, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(event.title)
                        .font(METypography.rowTitle)
                        .foregroundStyle(event.isPast ? MEColors.textSecondary : MEColors.textPrimary)
                    if event.isNow {
                        METagPill(text: "Now", tint: MEColors.accent, background: MEColors.accentSoft)
                    }
                }
                HStack(spacing: 8) {
                    Label(event.platform.rawValue, systemImage: event.platform.symbol)
                    Text("·")
                    Text(event.participants.map(\.name).joined(separator: ", "))
                        .lineLimit(1)
                }
                .font(METypography.metadata)
                .foregroundStyle(MEColors.textTertiary)
            }

            Spacer(minLength: MESpacing.sm)

            if let linkedID = event.linkedMeetingID {
                if event.isNow {
                    MEPrimaryButton(title: "Open live notes", systemImage: "doc.text") {
                        store.openMeeting(linkedID)
                    }
                } else {
                    MESecondaryButton(title: "View notes", systemImage: "doc.text") {
                        store.openMeeting(linkedID)
                    }
                }
            } else {
                MESecondaryButton(title: "Create notes", systemImage: "square.and.pencil") {
                    store.createNewNote(
                        startRecording: false,
                        title: event.title,
                        platform: event.platform,
                        participants: event.participants
                    )
                }
            }
        }
        .padding(.horizontal, MESpacing.md)
        .padding(.vertical, 12)
    }
}
