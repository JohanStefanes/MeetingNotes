import Foundation

/// A photo taken during a meeting, stored as "shots/<folder>/<second>.jpg" like the Mac app's screenshots.
public struct Photo: Identifiable, Hashable, Codable, Sendable {
    public var time: Double, path: String
    public var id: String { path }
    public init(time: Double, path: String) { (self.time, self.path) = (time, path) }
}

extension MeetingFile {
    public static func photos(_ md: String) -> [Photo] {
        Pattern(#"\[(\d+):(\d\d):(\d\d)\] !\[\]\((.+?)\)"#).all(section("Screenshots", in: md)).map { g in
            let n = (1...3).map { Double(g[$0] ?? "") ?? 0 }
            return Photo(time: n[0] * 3600 + n[1] * 60 + n[2], path: g[4]!)
        }
    }

    public static func settingPhotos(_ photos: [Photo], in md: String) -> String {
        replacing("Screenshots", in: md, with: photos.sorted { $0.time < $1.time }.map { "- [\(stamp($0.time))] ![](\($0.path))" }.joined(separator: "\n"))
    }
}

/// What the app shows of a meeting file.
public struct Meeting: Identifiable, Hashable, Sendable {
    public let stem: String, content: String
    public let title: String?, date: Date, project: String, attendees: [String]
    public let lines: [Line], summary: String, notes: String, photos: [Photo]
    private let search: String

    /// Date and minute: stays the same when the title changes. Undated files use their name.
    public var id: String

    public init(stem: String, content: String, modified: Date = .distantPast) {
        (self.stem, self.content) = (stem, content)
        id = MeetingFile.date(stem: stem) == nil ? stem : String(stem.prefix(15))
        title = MeetingFile.title(stem: stem)
        date = MeetingFile.date(stem: stem) ?? modified
        project = MeetingFile.header("Projekt", in: content) ?? ""
        attendees = MeetingFile.header("Teilnehmer", in: content)?.components(separatedBy: ", ") ?? []
        lines = MeetingFile.lines(content)
        summary = MeetingFile.section("Zusammenfassung", in: content)
        notes = MeetingFile.section("Meine Notizen", in: content)
        photos = MeetingFile.photos(content)
        search = (stem.replacingOccurrences(of: "-", with: " ") + "\n" + content).lowercased()
    }

    public static func == (a: Meeting, b: Meeting) -> Bool { a.stem == b.stem && a.content == b.content }
    public func hash(into h: inout Hasher) { h.combine(stem) }

    public func matches(_ query: String) -> Bool { query.lowercased().split(separator: " ").allSatisfy { search.contains($0) } }

    public var speakers: [String] {   // in order of appearance, for stable colours
        var seen = Set<String>()
        return lines.compactMap(\.speaker).filter { seen.insert($0).inserted }
    }

    public var preview: String {
        let text = summary.isEmpty ? lines.prefix(4).map(\.text).joined(separator: " ") : summary.components(separatedBy: "\n")[0]
        return String((text.isEmpty ? notes : text).prefix(180))
    }

    public var openTodos: Int { summary.components(separatedBy: "\n").filter { $0.hasPrefix("- [ ] ") }.count }
}

extension Speakers {
    /// After a new speaker pass: keeps the names already given, by who talked at the same moments before.
    public static func keepingNames(from old: [Line], in new: [Line]) -> [Line] {
        func isNumbered(_ s: String) -> Bool { Pattern(#"^Sprecher \d+$"#).matches(s) }
        var votes: [String: [String: Int]] = [:]
        for l in new {
            guard let spk = l.speaker, isNumbered(spk), let before = old.last(where: { $0.start <= l.start + 1 })?.speaker else { continue }
            votes[spk, default: [:]][before, default: 0] += l.text.count
        }
        var used = Set(new.compactMap(\.speaker).filter { !isNumbered($0) }), names: [String: String] = [:]
        for (spk, v) in votes.sorted(by: { $0.value.values.reduce(0, +) > $1.value.values.reduce(0, +) }) {
            if let best = v.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key, !isNumbered(best), used.insert(best).inserted { names[spk] = best }
        }
        return new.map { l in
            var l = l
            if let s = l.speaker { l.speaker = names[s] ?? s }
            return l
        }
    }
}
