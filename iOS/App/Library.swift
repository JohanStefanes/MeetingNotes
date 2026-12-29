import MeetingCore
import SwiftUI

/// The meeting files in the app's Documents folder (visible in the Files app).
@MainActor @Observable
final class Library {
    static let shared = Library()
    private(set) var meetings: [Meeting] = []
    @ObservationIgnored var onChange: () -> Void = {}   // sync hooks in here

    let folder = URL.documentsDirectory
    nonisolated static let support = URL.applicationSupportDirectory.appending(path: "MeetingNotes")

    init() {
        try? FileManager.default.createDirectory(at: folder.appending(path: "audio"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: Self.support, withIntermediateDirectories: true)
        refresh()
    }

    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let old = Dictionary(uniqueKeysWithValues: meetings.map { ($0.stem, $0) })
        var seen = Set<String>()
        meetings = files.filter { $0.pathExtension == "md" && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .compactMap { url in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let stem = url.deletingPathExtension().lastPathComponent
                var m = old[stem].flatMap { $0.content == text ? $0 : nil }   // parsing is the slow part
                    ?? Meeting(stem: stem, content: text, modified: (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                if !seen.insert(m.id).inserted { m.id = stem }   // two files of the same minute
                return m
            }
            .sorted { $0.date > $1.date }
    }

    subscript(id: String) -> Meeting? { meetings.first { $0.id == id } }
    var projects: [String] { Set(meetings.map(\.project)).subtracting([""]).sorted() }
    func url(_ m: Meeting) -> URL { folder.appending(path: m.stem + ".md") }
    func audio(_ id: String) -> URL? {
        let url = folder.appending(path: "audio/\(id).m4a")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Reads the file afresh, so a change that came in through sync a moment ago is kept.
    func update(_ id: String, _ change: (String) -> String) {
        guard let m = self[id], let text = try? String(contentsOf: url(m), encoding: .utf8) else { return }
        let new = change(text)
        if new != text { write(new, to: url(m)) }
    }

    func create(id: String, title: String, content: String) {
        write(content, to: folder.appending(path: (MeetingFile.date(stem: id).map { MeetingFile.stem(date: $0, title: title) } ?? id) + ".md"))
    }

    private func write(_ text: String, to url: URL) {
        do { try Data(text.utf8).write(to: url, options: .atomic) } catch { Session.shared.error = "Couldn't save: \(error.localizedDescription)" }
        refresh(); onChange()
    }

    /// A date-stamped name that is still free.
    func freeDate(_ date: Date = .now) -> Date {
        var d = date
        while self[MeetingFile.stem(date: d, title: "")] != nil || Session.shared.jobExists(MeetingFile.stem(date: d, title: "")) { d += 60 }
        return d
    }

    func newNote() -> String {
        let id = MeetingFile.stem(date: freeDate(), title: "")
        create(id: id, title: "Note", content: MeetingFile.build(stem: id + "_Note", audio: nil, lines: []))
        return id
    }

    func rename(_ id: String, to title: String) {
        guard let m = self[id], let date = MeetingFile.date(stem: m.stem) else { return }
        let stem = MeetingFile.stem(date: date, title: title)
        guard stem != m.stem, !FileManager.default.fileExists(atPath: folder.appending(path: stem + ".md").path) else { return }
        for ext in ["md", "json"] {
            try? FileManager.default.moveItem(at: folder.appending(path: "\(m.stem).\(ext)"), to: folder.appending(path: "\(stem).\(ext)"))
        }
        refresh(); onChange()
    }

    func saveSummary(_ s: Summary, for id: String) {
        update(id) { MeetingFile.insertingSummary(s.markdown, in: $0) }
        guard let m = self[id] else { return }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? enc.encode(s).write(to: folder.appending(path: m.stem + ".json"), options: .atomic)
        if m.title == nil { rename(id, to: s.title) }
    }

    func renameSpeaker(_ old: String, to new: String, in id: String) {
        update(id) { MeetingFile.renamingSpeaker(old, to: new, in: $0) }
        guard let m = self[id] else { return }
        let url = folder.appending(path: m.stem + ".json")
        if var s = try? JSONDecoder().decode(Summary.self, from: Data(contentsOf: url)) {
            for i in s.todos.indices where s.todos[i].owner == old { s.todos[i].owner = new }
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try? enc.encode(s).write(to: url, options: .atomic)
        }
    }

    func delete(_ id: String) {
        guard let m = self[id] else { return }
        let fm = FileManager.default
        for p in ["\(m.stem).md", "\(m.stem).json", "audio/\(id).m4a"] + m.photos.map(\.path) { try? fm.removeItem(at: folder.appending(path: p)) }
        try? fm.removeItem(at: Self.segments(id))
        refresh(); onChange()
    }

    // MARK: recognised sentences, kept to assign speakers again later

    static func segments(_ id: String) -> URL { support.appending(path: "segments/\(id).json") }

    static func saveSegments(_ s: [MeetingCore.Segment], _ id: String) {
        try? FileManager.default.createDirectory(at: segments(id).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(s).write(to: segments(id), options: .atomic)
    }

    static func loadSegments(_ id: String) -> [MeetingCore.Segment]? { try? JSONDecoder().decode([MeetingCore.Segment].self, from: Data(contentsOf: segments(id))) }

    // MARK: dictionary (the Mac app's file, synced with it)

    var dictionary: String {
        get { (try? String(contentsOf: folder.appending(path: "Wörterbuch.txt"), encoding: .utf8)) ?? "" }
        set { try? Data(newValue.utf8).write(to: folder.appending(path: "Wörterbuch.txt"), options: .atomic); onChange() }
    }
}
