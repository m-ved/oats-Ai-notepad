import SwiftUI

typealias ViewState<Value> = SwiftUI.State<Value>

extension Notification.Name {
    static let oatsFind = Notification.Name("oats.find")
    static let oatsPreferences = Notification.Name("oats.preferences")
    static let oatsMeetingPanel = Notification.Name("oats.meetingPanel")
}

@MainActor
struct MeetingWorkspace: View {
    enum Page: Equatable { case home, favorites, collection(String), editor, models, preferences, diagnostics, recovery, trash, recordings }
    @ObservedObject var session: SessionController
    @ObservedObject var store: MeetingLibraryStore
    var firstLaunch = false
    @AppStorage("oats.onboarded") private var onboarded = false
    @ViewState private var onboarding = false
    @ViewState private var purgeID: UUID?
    @ViewState var page: Page = .home
    @ViewState var sidebar = true
    @ViewState private var query = ""
    @ViewState private var delete = false
    @ViewState private var panel = true
    @ViewState private var assignCollection = false
    @ViewState private var collectionName = ""
    @AppStorage("oats.timestamps") private var timestamps = true
    @AppStorage("oats.appearance") private var appearance = "System"
    @AppStorage("oats.exportsRepeatedLines") private var exportsRepeats = false
    @AppStorage(MeetingExport.hidesRepeatsKey) private var hidesRepeats = true
    @FocusState private var searching: Bool

    private var current: LocalNote? { store.note(store.selected) }
    private var busy: Bool { !session.phase.canStart || session.finalizingTranscript }
    private var collections: [String] { Set(store.notes.compactMap(\.collection)).sorted() }
    private var ordered: [LocalNote] { store.notes.sorted { $0.modified > $1.modified } }
    private var heading: String {
        switch page {
        case .favorites: "Favorites"
        case .collection(let name): name
        case .home: "Your meetings"
        case .models: "Local models"
        case .preferences: "Preferences"
        case .diagnostics: "Developer mode"
        case .recovery: "Recovery"
        case .trash: "Recently deleted"
        case .recordings: "Recordings"
        case .editor: current?.heading ?? "Meeting"
        }
    }

    var body: some View {
        GeometryReader { geometry in
            HSplitView {
                if sidebar && geometry.size.width >= 800 { navigation }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Button { sidebar.toggle() } label: { Image(systemName: "sidebar.left") }
                            .help("Toggle sidebar").disabled(geometry.size.width < 800)
                        Menu("Library") {
                            Button("Home") { navigate(.home) }
                            Button("Favorites") { navigate(.favorites) }
                            ForEach(collections, id: \.self) { name in Button(name) { navigate(.collection(name)) } }
                            Button("Local models") { navigate(.models) }
                            Button("Preferences") { navigate(.preferences) }
                            Button("Find meeting") { navigate(.home); searching = true }.keyboardShortcut("f")
                            Button("Recordings") { navigate(.recordings) }
                            Button("Recently deleted") { navigate(.trash) }
                            Button("Recovery") { navigate(.recovery) }
                            Button("Developer mode") { navigate(.diagnostics) }
                        }.fixedSize()
                        if busy { Button(session.phase.rawValue) { if let id = store.captureNote { open(id) } } }
                        Spacer()
                        if page != .home { creationActions }
                    }.padding(.horizontal, 20).frame(height: 49)
                    Divider()
                    if busy || (page == .editor && store.captureNote == store.selected && session.phase != .idle) {
                        RecordingStrip(session: session)
                    }
                    switch page {
                    case .home, .favorites, .collection: home
                    case .editor:
                        if let item = current { editor(item) }
                    case .models, .preferences: settings
                    case .trash, .recovery: retainedItems
                    case .diagnostics: CaptureWindow(session: session)
                    case .recordings:
                        RecordingsPage(shelf: store.recordings, finder: store.speakerFinder, store: store, session: session, busy: busy, open: open)
                    }
                }.frame(minWidth: 450, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }.frame(minWidth: 560, minHeight: 540)
        .background(MEColors.canvas).foregroundStyle(MEColors.textPrimary).tint(MEColors.accent)
        .preferredColorScheme(appearance == "System" ? nil : appearance == "Dark" ? .dark : .light)
        .onAppear {
            if store.hasRecovery { page = .recovery }
            else if firstLaunch && !onboarded { onboarding = true }
        }
        .sheet(isPresented: $onboarding) {
            LocalOnboarding(finish: { onboarded = true; onboarding = false },
                            models: { onboarded = true; onboarding = false; navigate(.models) })
        }
        .alert("Permanently delete this meeting?", isPresented: Binding(get: { purgeID != nil }, set: { if !$0 { purgeID = nil } }), presenting: purgeID) { id in
            Button("Cancel", role: .cancel) {}
            Button("Delete permanently", role: .destructive) { store.purge(id); purgeID = nil }
        } message: { _ in Text("This removes the note and its retained transcript from Recently Deleted. Any kept audio stays in Recordings. This action cannot be undone.") }
        .onReceive(NotificationCenter.default.publisher(for: .oatsFind)) { _ in navigate(.home); searching = true }
        .onReceive(NotificationCenter.default.publisher(for: .oatsPreferences)) { _ in navigate(.preferences) }
        .onReceive(NotificationCenter.default.publisher(for: .oatsMeetingPanel)) { _ in
            if page == .editor && current?.isMeeting == true { panel.toggle() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in store.flush() }
        .alert("Local storage needs attention", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") {}
        } message: { Text(store.error ?? "") }
        .alert("Move this meeting to Recently Deleted?", isPresented: $delete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let id = store.selected, store.delete(id) { store.selected = nil; page = .home }
            }
        } message: { Text("Restore the note and its retained transcript from Recently Deleted. Kept audio stays in Recordings, and exports stay on disk.") }
        .alert("File in collection", isPresented: $assignCollection) {
            TextField("Collection name", text: $collectionName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let id = store.selected {
                    let name = collectionName.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.edit(id) { $0.collection = name.isEmpty ? nil : name }
                }
            }
        } message: { Text("Use an existing or new name. An empty name removes the meeting from its collection.") }
    }

    private var creationActions: some View {
        HStack(spacing: 8) {
            Button("Blank note", systemImage: "square.and.pencil") { create(false) }.keyboardShortcut("n")
            Button { create(true) } label: {
                Label(busy ? "Return to meeting" : "New meeting", systemImage: busy ? "waveform" : "plus.circle")
                    .fontWeight(.semibold).padding(.horizontal, 10).padding(.vertical, 5)
                    .foregroundStyle(MEColors.accentOnFill).background(MEColors.accent, in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain).keyboardShortcut("n", modifiers: [.command, .shift])
        }
    }

    private func navigate(_ target: Page) { store.flush(); page = target }
    private func resetSetupChoices() {
        guard !busy else { return }
        session.consent = false
        session.save = false
        session.retainTranscript = false
    }
    private func create(_ meeting: Bool) {
        store.flush()
        if meeting, busy, let id = store.captureNote { open(id); return }
        resetSetupChoices()
        store.create(meeting: meeting)
        page = .editor
        panel = true
    }
    private func open(_ id: UUID) {
        store.flush()
        if store.selected != id { resetSetupChoices() }
        store.selected = id
        page = .editor
    }

    private func link(_ text: String, _ icon: String, _ target: Page) -> some View {
        Button { navigate(target) } label: {
            Label(text, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).padding(7)
                .background(page == target ? MEColors.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain)
    }
    private var navigation: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "text.badge.plus").foregroundStyle(MEColors.accentOnFill)
                    .frame(width: 28, height: 28).background(MEColors.accent, in: RoundedRectangle(cornerRadius: 7))
                Text("Oats AI-Notepad").font(.headline)
                Spacer()
                Button { create(false) } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.plain).help("New blank note")
            }.padding(.vertical, 10)
            TextField("Search meetings", text: $query).textFieldStyle(.roundedBorder)
                .onChange(of: query) { _, _ in navigate(.home) }.padding(.bottom, 8)
            link("Home", "house", .home)
            link("Favorites", "star", .favorites)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if !collections.isEmpty {
                        Text("Collections").font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 16)
                        ForEach(collections, id: \.self) { name in link(name, "folder", .collection(name)) }
                    }
                    if !ordered.isEmpty {
                        Text("Recently edited")
                            .font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 16)
                        ForEach(ordered.prefix(8)) { item in
                            Button { open(item.id) } label: {
                                Label(item.heading, systemImage: "doc.text").lineLimit(1).padding(5)
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if store.hasRecovery { link("Recovery", "arrow.clockwise", .recovery) }
            link("Recordings", "waveform", .recordings)
            link("Recently deleted (\(store.deleted.count))", "trash", .trash)
            Divider().padding(.vertical, 4)
            link("Local models", "externaldrive", .models)
            link("Preferences", "gearshape", .preferences)
            link("Developer mode", "slider.horizontal.3", .diagnostics)
        }.padding(12).frame(minWidth: 156, idealWidth: 205, maxWidth: 300, maxHeight: .infinity)
            .background(MEColors.sidebar)
    }

    private var home: some View {
        let visible = ordered.filter { item in
            guard item.matches(query) else { return false }
            if page == .favorites { return item.favorite }
            if case .collection(let name) = page { return item.collection == name }
            return true
        }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased()).font(.caption.weight(.semibold)).tracking(0.7).foregroundStyle(.secondary)
                if store.hasRecovery {
                    Button { navigate(.recovery) } label: {
                        Label("Review interrupted meetings", systemImage: "arrow.counterclockwise")
                    }
                }
                if !store.failing.isEmpty {
                    HStack {
                        Label("\(store.failing.count) \(store.failing.count == 1 ? "note is" : "notes are") not saved. Edits are kept while the app is open.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(MEColors.warning)
                        Button("Try again") { store.flush(requested: true) }
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack { Text(heading).font(.largeTitle.bold()); Spacer(); if page == .home { creationActions } }
                    VStack(alignment: .leading) { Text(heading).font(.largeTitle.bold()); if page == .home { creationActions } }
                }
                HStack {
                    Label("\(visible.count) saved locally", systemImage: "internaldrive").foregroundStyle(.secondary)
                    Spacer()
                    TextField("Search notes and transcripts", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 210).focused($searching)
                }.padding(.top, 16)
                Divider()
                if visible.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "No meetings here yet" : "No matching meetings", systemImage: "doc.text",
                        description: Text(query.isEmpty ? "Create a meeting or a blank note to begin." : "Try another title or a word from your notes."))
                        .padding(.vertical, 48).frame(maxWidth: .infinity)
                }
                ForEach(["Today", "Yesterday", "Previous 7 days", "Earlier"], id: \.self) { group in
                    let rows = visible.filter { dateGroup($0.modified) == group }
                    if !rows.isEmpty { Text(group).font(.headline).padding(.top, 6) }
                    ForEach(rows) { item in
                        HStack {
                            Button { open(item.id) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(item.heading).font(.headline).lineLimit(1)
                                        if let name = item.collection {
                                            Text(name).font(.caption).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
                                                .foregroundStyle(MEColors.accent).background(MEColors.accentSoft, in: Capsule())
                                        }
                                    }
                                    Text(item.body.isEmpty ? (item.collection ?? "Local note") : item.body).lineLimit(1).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            VStack(alignment: .trailing, spacing: 3) {
                                Text(item.modified, style: .time)
                                if let seconds = item.duration { Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))) }
                            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Button { store.edit(item.id) { $0.favorite.toggle() } } label: {
                                Image(systemName: item.favorite ? "star.fill" : "star")
                            }.buttonStyle(.plain).accessibilityLabel("Toggle favorite")
                        }
                        Divider()
                    }
                }
            }.padding(32).frame(maxWidth: 980)
        }.frame(maxWidth: .infinity)
    }

    private func dateGroup(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date >= calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: Date()))! ? "Previous 7 days" : "Earlier"
    }

    private var retainedItems: some View {
        let recovery = page == .recovery
        let items = recovery ? store.recovered : store.deleted
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text(heading).font(.largeTitle.bold())
                Text(recovery ? "Review interrupted work before returning it to your library." : "Restore a meeting or permanently remove its local note and transcript.")
                    .foregroundStyle(.secondary)
                if recovery && !store.damagedJournals.isEmpty {
                    Label("Some recovery files are damaged. Readable drafts can be restored. Their original files are preserved for inspection.",
                          systemImage: "exclamationmark.triangle").foregroundStyle(MEColors.warning)
                }
                if items.isEmpty && !(recovery && store.hasRecovery) {
                    ContentUnavailableView(recovery ? "No interrupted meetings" : "No deleted meetings", systemImage: recovery ? "checkmark.circle" : "trash")
                }
                ForEach(items) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.heading).font(.headline)
                            Text(item.modified, style: .date).foregroundStyle(.secondary)
                            if let count = item.transcript?.count { Text("\(count) saved transcript segments").font(.caption) }
                        }
                        Spacer()
                        Button("Restore") { if recovery { store.recover(item.id) } else { store.restore(item.id) } }
                        if !recovery { Button("Delete permanently…", role: .destructive) { purgeID = item.id } }
                    }
                    Divider()
                }
            }.padding(32)
        }
    }

    private func editor(_ item: LocalNote) -> some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 800
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Untitled note", text: binding(item, \.title), axis: .vertical)
                        .lineLimit(1...3).font(.title.bold()).textFieldStyle(.plain)
                    Text((item.created ?? item.modified).formatted(date: .abbreviated, time: .shortened) +
                         (item.duration.map { "  ·  " + TranscriptWorkspace.timestamp($0) } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button { store.edit(item.id) { $0.favorite.toggle() } } label: { Image(systemName: item.favorite ? "star.fill" : "star") }
                        Button(item.collection ?? "Collection", systemImage: "folder") { collectionName = item.collection ?? ""; assignCollection = true }
                        exportMenu(item)
                        Button { delete = true } label: { Image(systemName: "trash") }.disabled(busy && store.captureNote == item.id)
                        Spacer()
                        if item.isMeeting == true {
                            Button { panel.toggle() } label: { Image(systemName: "sidebar.right") }.help("Show or hide meeting panel")
                        }
                    }.controlSize(.small)
                    Divider()
                    Text("Notes").font(.headline)
                    TextEditor(text: binding(item, \.body)).font(.body).lineSpacing(4).scrollContentBackground(.hidden)
                        .accessibilityLabel("Meeting notes")
                    Button(store.pending.contains(item.id) ? "Save pending edits" : "Saved on this Mac") { store.flush(requested: true) }
                        .keyboardShortcut("s").buttonStyle(.plain).foregroundStyle(.secondary)
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if item.isMeeting == true && panel {
                    Divider()
                    Group {
                        if (item.transcript?.isEmpty == false || item.duration != nil) && (!busy || store.captureNote != item.id) {
                            SavedTranscriptPane(item: item, ephemeral: store.captureNote == item.id ? session.transcript.segments : [],
                                                ephemeralGap: store.captureNote == item.id ? session.transcript.untranscribedSeconds : 0,
                                                busy: busy, store: store,
                                                correct: { store.correctSpeakers(item.id, $0) },
                                                undo: { store.undoSpeakerCorrection(item.id) }).equatable()
                        } else if !busy || store.captureNote == item.id {
                            CaptureWindow(session: session, developer: false, showTranscript: store.captureNote == item.id)
                        } else { Text("Another meeting is active.").padding() }
                    }.frame(width: wide ? min(geo.size.width * 0.47, 510) : nil, height: wide ? nil : geo.size.height * 0.57)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(MEColors.panel)
                }
            }
        }
    }

    private func binding(_ item: LocalNote, _ key: WritableKeyPath<LocalNote, String>) -> Binding<String> {
        Binding(get: { store.note(item.id)?[keyPath: key] ?? "" }, set: { value in store.edit(item.id) { $0[keyPath: key] = value } })
    }

    private func exportMenu(_ item: LocalNote) -> some View {
        func segments() -> [TranscriptionSegment] {
            if let saved = item.transcript { return saved }
            return store.captureNote == item.id ? session.transcript.segments : []
        }
        return Menu("Share") {
            Button("Copy notes") { MeetingExport.copy(item.body) }
            Button("Copy transcript") { MeetingExport.copy(MeetingExport.lines(segments(), timestamps: timestamps, speakers: item.speakers,
                                                                                repeated: exportsRepeats || !hidesRepeats || item.showsRepeatedLines == true)) }
            Divider()
            Toggle("Include timestamps", isOn: $timestamps)
            if hidesRepeats { Toggle("Include repeated microphone lines", isOn: $exportsRepeats) }
            ForEach([true, false], id: \.self) { markdown in
                Button(markdown ? "Export Markdown…" : "Export plain text…") {
                    do { try MeetingExport.save(item, segments: segments(), markdown: markdown, timestamps: timestamps,
                                                repeated: exportsRepeats || !hidesRepeats) }
                    catch { store.error = error.localizedDescription }
                }
            }
        }.fixedSize()
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(heading).font(.largeTitle.bold())
                if page == .models {
                    LocalModelsPage(workspace: session.transcript, busy: busy)
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Speaker detection · Experimental", systemImage: "person.2.wave.2").font(.headline)
                        Text("Used only when you choose Find speakers on a meeting whose raw audio you kept.").foregroundStyle(.secondary)
                        SpeakerModelRow(finder: store.speakerFinder)
                    }.padding(20).background(MEColors.elevated, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Picker("Appearance", selection: $appearance) { ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) } }
                    Toggle("Include timestamps in transcript exports", isOn: $timestamps)
                    Toggle("Hide microphone lines that repeat the application audio", isOn: $hidesRepeats)
                    Text("Only exact copies heard at the same moment are hidden. They stay saved, and you can show or export them.")
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                    Text("Privacy & storage").font(.title2.bold())
                    Label("\(store.notes.count) in the library · \(store.deleted.count) recently deleted", systemImage: "internaldrive")
                    Button("Manage recently deleted meetings") { navigate(.trash) }
                    Button("Manage kept recordings") { navigate(.recordings) }
                    Button("Review setup and permissions") { onboarding = true }
                    Text("Notes autosave locally. Choose transcript and raw audio retention separately during meeting setup.")
                }
            }.padding(32).frame(maxWidth: 720, alignment: .leading)
        }
    }
}

/// Equatable so that typing in the notes does not rebuild a long transcript.
private struct SavedTranscriptPane: View, Equatable {
    nonisolated static func == (old: Self, new: Self) -> Bool {
        old.item.id == new.item.id && old.item.transcript == new.item.transcript
            && old.item.speakers == new.item.speakers && old.item.recording == new.item.recording
            && old.item.showsRepeatedLines == new.item.showsRepeatedLines
            && old.item.untranscribedSeconds == new.item.untranscribedSeconds && old.ephemeralGap == new.ephemeralGap
            && old.ephemeral == new.ephemeral && old.busy == new.busy
    }

    let item: LocalNote
    let ephemeral: [TranscriptionSegment]
    let ephemeralGap: Double
    let busy: Bool
    let store: MeetingLibraryStore
    let correct: (SpeakerCorrection) -> Void
    let undo: () -> Void
    @AppStorage(MeetingExport.hidesRepeatsKey) private var hidesRepeats = true
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Transcript").font(.title2.bold())
                Spacer()
                if item.transcript?.isEmpty == false { FindSpeakersButton(item: item, busy: busy, store: store) }
            }
            let segments = item.transcript ?? ephemeral
            if let text = TranscriptWorkspace.gapDescription(item.transcript == nil ? ephemeralGap : item.untranscribedSeconds ?? 0) {
                Label(text, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(MEColors.warning)
            }
            if !segments.isEmpty {
                if item.transcript == nil { Text("Available in memory until the next meeting or quit.").font(.caption) }
                let roster = SpeakerRoster(segments: segments, speakers: item.speakers, findsRepeats: hidesRepeats)
                let showing = item.showsRepeatedLines == true
                let shown = showing || roster.echoes.isEmpty ? segments : segments.filter { !roster.echoes.contains($0.id) }
                if !roster.echoes.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Label("\(roster.echoes.count) microphone \(roster.echoes.count == 1 ? "line repeats" : "lines repeat") the application audio. Headphones prevent this.",
                              systemImage: "speaker.wave.2").font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(showing ? "Hide" : "Show") { store.edit(item.id, touch: false) { $0.showsRepeatedLines = showing ? nil : true } }
                            .controlSize(.small)
                    }
                }
                if item.transcript == nil {
                    TranscriptReader(segments: shown, live: false, roster: roster, possibleEchoes: roster.possibleEchoes)
                } else {
                    SpeakerSummary(roster: roster, canUndo: item.speakers?.canUndo == true,
                                   correct: correct, undo: undo)
                    TranscriptReader(segments: shown, live: false, roster: roster, possibleEchoes: roster.possibleEchoes,
                                     newSpeaker: item.speakers?.nextSpeaker ?? .numbered(1), correct: correct)
                }
            } else {
                ContentUnavailableView("No retained transcript", systemImage: "text.bubble",
                    description: Text("You can enable transcript retention before starting a meeting."))
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
