import MeetingCore
import SwiftUI
import UniformTypeIdentifiers

struct MeetingList: View {
    private let library = Library.shared, session = Session.shared
    @AppStorage("onboarded") private var onboarded = false
    @State private var path: [String] = []
    @State private var query = ""
    @State private var project = ""
    @State private var live = false
    @State private var settings = false
    @State private var importing = false
    @State private var deleting: Meeting?

    private var shown: [Meeting] { library.meetings.filter { (project.isEmpty || $0.project == project) && (query.isEmpty || $0.matches(query)) } }

    private var groups: [(name: String, meetings: [Meeting])] {
        var out: [(name: String, meetings: [Meeting])] = []
        for m in shown {
            let n = Self.group(m.date)
            if out.last?.name == n { out[out.count - 1].meetings.append(m) } else { out.append((n, [m])) }
        }
        return out
    }

    static func group(_ d: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(d) { return "Today" }
        if c.isDateInYesterday(d) { return "Yesterday" }
        if d > .now.addingTimeInterval(-7 * 86400) { return "Last 7 days" }
        return d.formatted(.dateTime.month(.wide).year())
    }

    var body: some View {
        @Bindable var session = session
        NavigationStack(path: $path) {
            List {
                if library.projects.count > 0 { projects }
                ForEach(groups, id: \.name) { g in
                    Section {
                        ForEach(g.meetings) { m in
                            NavigationLink(value: m.id) { MeetingRow(meeting: m, stage: session.stages[m.id]) }
                                .listRowBackground(Theme.card)
                                .swipeActions { Button("Delete", systemImage: "trash") { deleting = m }.tint(.red) }
                        }
                    } header: { SectionLabel(g.name) }
                }
            }
            .scrollContentBackground(.hidden).background(Theme.canvas)
            .overlay { empty }
            .navigationTitle("Meetings")
            .navigationDestination(for: String.self) { MeetingDetail(id: $0) }
            .searchable(text: $query, prompt: "Search titles, people, words")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Settings", systemImage: "gearshape") { settings = true } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Add", systemImage: "plus") {
                        Button("New note", systemImage: "square.and.pencil") { path = [library.newNote()] }
                        Button("Import audio", systemImage: "square.and.arrow.down") { importing = true }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { recordBar }
        }
        .fullScreenCover(isPresented: $live) { LiveView() }
        .sheet(isPresented: $settings) { SettingsView() }
        .sheet(isPresented: Binding(get: { !onboarded }, set: { _ in })) { Onboarding().interactiveDismissDisabled() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .movie]) { r in
            if case .success(let url) = r { Task { await session.importAudio(url) } }
        }
        .alert("Delete this meeting?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { m in
            Button("Delete", role: .destructive) { library.delete(m.id) }
        } message: { _ in Text("Transcript, notes and audio are removed, also on your Mac if sync is on.") }
        .modifier(ErrorAlert(active: !live))
        .onChange(of: session.state == .idle, initial: true) { _, idle in live = !idle }
        #if DEBUG
        .onAppear { if Demo.screen == "settings" { settings = true } }
        #endif
        .onChange(of: session.finished, initial: true) { _, id in
            guard let id else { return }
            path = [id]; session.finished = nil
        }
    }

    private var projects: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach([""] + library.projects, id: \.self) { p in
                    Button(p.isEmpty ? "All" : p) { project = p }.buttonStyle(.plain).chip(project == p)
                        .accessibilityAddTraits(project == p ? .isSelected : [])
                }
            }
        }
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }

    @ViewBuilder private var empty: some View {
        if library.meetings.isEmpty {
            ContentUnavailableView("No meetings yet", systemImage: "waveform", description: Text("Put the iPhone on the table and tap Record."))
        } else if shown.isEmpty { ContentUnavailableView.search(text: query) }
    }

    @ViewBuilder private var recordBar: some View {
        if session.state == .idle {
            Button { Task { await session.start() } } label: {
                HStack(spacing: 10) { RecordDot(); Text("Record").font(.headline) }
                    .padding(.horizontal, 30).frame(height: 56).foregroundStyle(.primary)
                    .glassEffect(.regular.tint(Theme.beige).interactive(), in: .capsule)
            }
            .buttonStyle(.plain).padding(.bottom, 6)
        } else {
            Button { live = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: session.state == .paused ? "pause.fill" : "waveform").foregroundStyle(Theme.accent)
                    Text(session.title.nonEmpty ?? "Recording").font(.headline).lineLimit(1)
                    Spacer()
                    Elapsed()
                }
                .padding(.horizontal, 20).frame(height: 56).glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain).padding(.horizontal, 20).padding(.bottom, 6)
        }
    }
}

struct Elapsed: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in Text(clock(Session.shared.elapsed)).monospacedDigit() }
    }
}

struct ErrorAlert: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content.alert("Something went wrong", isPresented: Binding(get: { active && Session.shared.error != nil }, set: { if !$0 { Session.shared.error = nil } })) {
            Button("OK") {}
        } message: { Text(Session.shared.error ?? "") }
    }
}

private struct MeetingRow: View {
    let meeting: Meeting, stage: Session.Stage?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(meeting.title ?? "Untitled meeting").font(.system(.title3, design: .serif)).lineLimit(2)
            if let stage { StageLabel(stage: stage) }
            else if !meeting.preview.isEmpty { Text(meeting.preview.replacing(#/\bSprecher (\d+)/#) { "Speaker \($0.1)" }).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2) }
            HStack(spacing: 10) {
                Text(meeting.date, format: Calendar.current.isDateInToday(meeting.date) || Calendar.current.isDateInYesterday(meeting.date)
                     ? .dateTime.hour().minute() : .dateTime.weekday().day().month().hour().minute())
                if !meeting.project.isEmpty { Label(meeting.project, systemImage: "folder").lineLimit(1) }
                if meeting.openTodos > 0 { Label("\(meeting.openTodos)", systemImage: "circle").accessibilityLabel("\(meeting.openTodos) open to-dos") }
            }
            .font(.caption).foregroundStyle(Theme.muted).labelStyle(TightLabel())
        }
        .padding(.vertical, 4)
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View { HStack(spacing: 4) { c.icon; c.title } }
}

struct StageLabel: View {
    let stage: Session.Stage
    var body: some View {
        HStack(spacing: 8) {
            switch stage {
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            default: ProgressView().controlSize(.small)
            }
            Text(text)
        }
        .font(.subheadline).foregroundStyle(Theme.muted)
    }
    private var text: String {
        switch stage {
        case .waitingForModels:
            if case .downloading(let p) = ModelStore.shared.state { "Downloading speech models, \(p.formatted(.percent.precision(.fractionLength(0))))" } else { "Preparing speech recognition" }
        case .transcribing(let p): "Transcribing, \(p.formatted(.percent.precision(.fractionLength(0))))"
        case .speakers: "Recognising speakers"
        case .summarizing: "Writing the summary"
        case .failed: "Not finished yet. Open to try again."
        }
    }
}
