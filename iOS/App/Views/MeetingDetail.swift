import MeetingCore
import SwiftUI

struct MeetingDetail: View {
    let id: String
    private let library = Library.shared, session = Session.shared
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab?
    @State private var player = Player()
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var newProject = ""
    @State private var addingProject = false
    @State private var deleting = false
    @State private var settings = false
    @State private var speaker: String?
    @State private var newName = ""
    @State private var people: Int?
    enum Tab: String, CaseIterable { case summary = "Summary", transcript = "Transcript", notes = "Notes", ask = "Ask" }

    var body: some View {
        if let m = library[id] { page(m) } else { ContentUnavailableView("This meeting was deleted", systemImage: "trash") }
    }

    private func current(_ m: Meeting) -> Tab {
        #if DEBUG
        if let t = Tab(rawValue: Demo.screen?.capitalized ?? "") { return t }
        #endif
        return tab ?? (!m.summary.isEmpty ? .summary : m.lines.isEmpty && session.stages[id] == nil ? .notes : .transcript)
    }

    private func page(_ m: Meeting) -> some View {
        VStack(spacing: 14) {
            header(m)
            Picker("View", selection: Binding(get: { current(m) }, set: { tab = $0 })) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).padding(.horizontal, 20)
            switch current(m) {
            case .summary: summary(m)
            case .transcript: transcript(m)
            case .notes: NotesEditor(id: id, notes: m.notes, photos: m.photos)
            case .ask: AskView(id: id, title: m.title ?? "", lines: m.lines, notes: m.notes, recipes: Recipe.all)
            }
        }
        .background(Theme.canvas)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu(m) } }
        .safeAreaInset(edge: .bottom) { if library.audio(id) != nil, current(m) == .summary || current(m) == .transcript { PlayerBar(player: player) } }
        .task(id: library.audio(id)) { if let url = library.audio(id) { player.load(url) } }
        .onDisappear { player.pause() }
        .alert("Rename meeting", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Save") { library.rename(id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("New project", isPresented: $addingProject) {
            TextField("Name", text: $newProject)
            Button("Save") { setProject(newProject) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Who is \(speaker.map(shownSpeaker) ?? "")?", isPresented: Binding(get: { speaker != nil }, set: { if !$0 { speaker = nil } }), presenting: speaker) { s in
            TextField("Name", text: $newName)
            Button("Save") { library.renameSpeaker(s, to: newName, in: id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("An existing name joins the two speakers.") }
        .alert("Delete this meeting?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { player.pause(); dismiss(); library.delete(id) }
        } message: { Text("Transcript, notes and audio are removed, also on your Mac if sync is on.") }
        .sheet(isPresented: $settings) { SettingsView() }
    }

    private func header(_ m: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { newTitle = m.title ?? ""; renaming = true } label: {
                Text(m.title ?? "Untitled meeting").font(.system(.title, design: .serif)).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain).accessibilityHint("Renames the meeting")
            HStack(spacing: 12) {
                Text(m.date, format: .dateTime.weekday().day().month().hour().minute())
                if player.duration > 0 { Text(Duration.seconds(player.duration).formatted(.units(allowed: [.hours, .minutes], width: .narrow))) }
                Menu {
                    ForEach(library.projects, id: \.self) { p in Button(p) { setProject(p) } }
                    Button("New project…") { newProject = ""; addingProject = true }
                    if !m.project.isEmpty { Button("Remove from project", role: .destructive) { setProject("") } }
                } label: { Label(m.project.nonEmpty ?? "Project", systemImage: "folder") }
            }
            .font(.subheadline).foregroundStyle(Theme.muted)
            if let stage = session.stages[id] {
                HStack {
                    StageLabel(stage: stage)
                    if case .failed(let why) = stage {
                        Spacer()
                        Button("Try again") { session.retry(id) }.accessibilityHint(why)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
    }

    private func setProject(_ p: String) { library.update(id) { MeetingFile.settingHeader("Projekt", p, in: $0) } }

    private func menu(_ m: Meeting) -> some View {
        Menu("More", systemImage: "ellipsis") {
            ShareLink("Share text", item: m.content)
            ShareLink("Share file", item: library.url(m))
            if let audio = library.audio(id) { ShareLink("Share audio", item: audio) }
            Divider()
            if !m.lines.isEmpty, session.stages[id] == nil {
                Button(m.summary.isEmpty ? "Summarise" : "Summarise again", systemImage: "sparkles") { summarize() }
                if library.audio(id) != nil, Library.loadSegments(id) != nil {
                    Menu("How many people spoke?", systemImage: "person.2") {
                        Button("Detect automatically") { relabel(nil) }
                        ForEach(1..<9) { n in Button(n == 1 ? "1 person" : "\(n) people") { relabel(n) } }
                    }
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
        }
    }

    private func relabel(_ n: Int?) { tab = .transcript; Task { await session.relabel(id, people: n) } }

    private func summarize() {
        guard Assistant.shared.hasKey else { settings = true; return }
        tab = .summary
        Task { await Assistant.shared.summarize(id) }
    }

    @ViewBuilder private func summary(_ m: Meeting) -> some View {
        if m.summary.isEmpty {
            ContentUnavailableView {
                Label("No summary yet", systemImage: "sparkles")
            } description: { Text(m.lines.isEmpty ? "It needs a transcript first." : "Decisions, to-dos and open questions, written by Claude.") } actions: {
                if !m.lines.isEmpty { Button(Assistant.shared.hasKey ? "Summarise" : "Add Claude API key", action: summarize).buttonStyle(.borderedProminent).disabled(session.stages[id] != nil) }
            }
        } else {
            ScrollView {
                MarkdownText(text: m.summary, play: library.audio(id) == nil ? nil : { player.play(from: $0) },
                             toggle: { line in library.update(id) { MeetingFile.togglingTodo(line, in: $0) } })
                    .card().padding(.horizontal, 20).padding(.bottom, 20)
            }
        }
    }

    @ViewBuilder private func transcript(_ m: Meeting) -> some View {
        if m.lines.isEmpty {
            ContentUnavailableView("No transcript", systemImage: "text.bubble", description: Text(session.stages[id] == nil ? "Nothing was recorded here." : "The text appears here in a moment."))
        } else {
            let speakers = m.speakers, now = player.playing ? m.lines.last { $0.start <= player.time }?.id : nil
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(m.lines) { l in
                        HStack(alignment: .top, spacing: 12) {
                            if let s = l.speaker { Avatar(name: s, color: Theme.speakers[(speakers.firstIndex(of: s) ?? 0) % Theme.speakers.count]) }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    if let s = l.speaker { speakerMenu(s, m) }
                                    Text(clock(l.start)).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                                }
                                Text(l.text).foregroundStyle(now == l.id ? Theme.accent : .primary)
                                    .contentShape(Rectangle()).onTapGesture { player.play(from: l.start) }
                                    .accessibilityAction(named: "Play from here") { player.play(from: l.start) }
                                    .contextMenu { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = l.text } }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 20)
            }
        }
    }

    private func speakerMenu(_ s: String, _ m: Meeting) -> some View {
        Menu {
            ForEach(m.attendees.filter { !m.speakers.contains($0) }, id: \.self) { a in Button(a) { library.renameSpeaker(s, to: a, in: id) } }
            Button("Rename…", systemImage: "pencil") { newName = s.hasPrefix("Sprecher ") ? "" : s; speaker = s }
        } label: { Text(shownSpeaker(s)).font(.subheadline.weight(.semibold)) }
            .tint(.primary)
    }
}

private struct PlayerBar: View {
    @Bindable var player: Player
    @State private var rate: Float = 1
    var body: some View {
        HStack(spacing: 12) {
            Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.title3).frame(width: 36, height: 44) }
                .accessibilityLabel(player.playing ? "Pause" : "Play")
            Slider(value: Binding(get: { player.time }, set: { player.seek($0) }), in: 0...max(player.duration, 1)).accessibilityLabel("Position")
            Text(clock(player.time)).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
            Button(rate == 1 ? "1×" : rate == 1.5 ? "1.5×" : "2×") { rate = rate == 1 ? 1.5 : rate == 1.5 ? 2 : 1; player.setRate(rate) }
                .font(.caption.weight(.semibold)).frame(minWidth: 34, minHeight: 44).accessibilityLabel("Speed")
        }
        .buttonStyle(.plain).padding(.horizontal, 16).frame(height: 54).glassEffect(.regular, in: .capsule).padding(.horizontal, 20).padding(.bottom, 4)
    }
}

/// Saves while typing; text that arrives through sync shows up unless you are typing yourself.
private struct NotesEditor: View {
    let id: String, notes: String, photos: [Photo]
    @State private var text = ""
    @State private var save: Task<Void, Never>?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(photos) { p in
                            if let image = UIImage(contentsOfFile: Library.shared.folder.appending(path: p.path).path) {
                                ShareLink(item: Library.shared.folder.appending(path: p.path)) {
                                    Image(uiImage: image).resizable().scaledToFill().frame(width: 110, height: 82).clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .accessibilityLabel("Photo at \(clock(p.time))")
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 8)
            }
            TextEditor(text: $text).focused($typing).scrollContentBackground(.hidden).padding(.horizontal, 16)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty { Text("Your notes").foregroundStyle(Theme.muted).padding(.horizontal, 21).padding(.top, 8).allowsHitTesting(false) }
                }
        }
        .onAppear { text = notes }
        .onChange(of: notes) { _, new in if !typing { text = new } }
        .onChange(of: text) {
            save?.cancel()
            save = Task { try? await Task.sleep(for: .seconds(0.8)); if !Task.isCancelled { write() } }
        }
        .onDisappear { save?.cancel(); write() }
    }

    private func write() {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines) != notes else { return }
        Library.shared.update(id) { MeetingFile.replacing("Meine Notizen", in: $0, with: text) }
    }
}
