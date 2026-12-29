import Foundation

/// One line of a transcript.
public struct Line: Identifiable, Equatable, Codable, Sendable {
    public var id: Int
    public var start: Double
    public var text: String
    public var speaker: String?   // "Sprecher 2", "Anna"; nil while live or with a single voice
    public init(id: Int, start: Double, text: String, speaker: String? = nil) {
        (self.id, self.start, self.text, self.speaker) = (id, start, text, speaker)
    }
}

/// The Markdown format of a meeting, identical to the Mac app's: "<yyyy-MM-dd_HHmm>_<Titel>.md" with the sections
/// "## Zusammenfassung", "## Transcript" and "## Meine Notizen".
public enum MeetingFile {
    // MARK: names

    private static func formatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmm"
        return f
    }

    public static func stem(date: Date, title: String) -> String {
        let d = formatter().string(from: date), s = slug(title)
        return s.isEmpty ? d : "\(d)_\(s)"
    }

    public static func date(stem: String) -> Date? { formatter().date(from: String(stem.prefix(15))) }

    /// "2026-11-07_1400_kundencall" → "kundencall"; nil when the meeting has no title yet.
    public static func title(stem: String) -> String? {
        guard date(stem: stem) != nil else { return stem }
        let rest = stem.dropFirst(16)
        return rest.isEmpty ? nil : rest.replacingOccurrences(of: "-", with: " ")
    }

    public static func slug(_ name: String) -> String {
        name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
    }

    // MARK: content

    public static func build(stem: String, audio: String?, attendees: [String] = [], lines: [Line], notes: String = "") -> String {
        var md = "# Meeting \(stem)\n"
        if let audio { md += "\nAudio: \(audio)\n" }
        if !attendees.isEmpty { md += "\nTeilnehmer: \(attendees.joined(separator: ", "))\n" }
        if !lines.isEmpty { md += "\n## Transcript\n\n\(transcript(lines))\n" }
        return notes.trimmed.isEmpty ? md : replacing("Meine Notizen", in: md, with: notes)
    }

    public static func stamp(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    static func transcript(_ lines: [Line]) -> String {
        lines.map { "[\(stamp($0.start))] \($0.speaker.map { "**\($0):** " } ?? "")\($0.text)  " }.joined(separator: "\n")
    }

    public static func replacingTranscript(in md: String, with lines: [Line]) -> String {
        let body = "\n## Transcript\n\n\(transcript(lines))\n"
        guard let r = range("Transcript", in: md) else { return md.trimmingCharacters(in: .newlines) + "\n" + body }
        return md.replacingCharacters(in: r, with: body)
    }

    // newer "**Anna:** text", older "Sprecher 2: text", single voice "text"
    private static let line = Pattern(#"^\[(\d+):(\d+):(\d+)\] (?:\*\*(.+?):\*\* |(Sprecher \d+): )?(.+?)\s*$"#)

    public static func lines(_ md: String) -> [Line] {
        var out: [Line] = []
        for l in section("Transcript", in: md).components(separatedBy: "\n") {
            guard l.hasPrefix("["), let g = line.groups(l), let text = g[6] else { continue }
            let n = (1...3).map { Double(g[$0] ?? "") ?? 0 }
            out.append(Line(id: out.count, start: n[0] * 3600 + n[1] * 60 + n[2], text: text, speaker: g[4] ?? g[5]))
        }
        return out
    }

    /// A "## heading" section including its heading, up to the next one.
    private static func range(_ heading: String, in md: String) -> Range<String.Index>? {
        guard let r = md.range(of: "\n## \(heading)\n") else { return nil }
        // from the heading's own newline: an empty section is directly followed by the next heading
        let end = md[md.index(before: r.upperBound)...].range(of: "\n## ")?.lowerBound ?? md.endIndex
        return r.lowerBound..<end
    }

    public static func section(_ heading: String, in md: String) -> String {
        guard let r = range(heading, in: md) else { return "" }
        return md[r].dropFirst("\n## \(heading)\n".count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Replaces a section at the end of the file; an empty body removes it. Lines that would read as a new section
    /// ("## …" typed into the notes) are pushed one level down, or everything after them would be lost next time.
    public static func replacing(_ heading: String, in md: String, with body: String) -> String {
        var md = md
        if let r = range(heading, in: md) { md.removeSubrange(r) }
        md = md.trimmingCharacters(in: .newlines) + "\n"
        let safe = body.trimmed.components(separatedBy: "\n").map { $0.hasPrefix("## ") ? "#" + $0 : $0 }.joined(separator: "\n")
        return safe.isEmpty ? md : md + "\n## \(heading)\n\n\(safe)\n"
    }

    /// Puts (or replaces) the rendered summary right before the transcript.
    public static func insertingSummary(_ body: String, in md: String) -> String {
        var md = md
        if let r = range("Zusammenfassung", in: md) { md.removeSubrange(r) }
        let section = "\n## Zusammenfassung\n\n\(body.trimmed)\n"
        if let t = range("Transcript", in: md) {
            md.insert(contentsOf: section, at: t.lowerBound)
            return md
        }
        return md.trimmingCharacters(in: .newlines) + "\n" + section
    }

    /// "Projekt: X" style line between the title and the first section.
    public static func header(_ key: String, in md: String) -> String? {
        for l in md.components(separatedBy: "\n") {
            if l.hasPrefix("## ") { return nil }
            if l.hasPrefix("\(key): ") { return l.dropFirst(key.count + 2).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    public static func settingHeader(_ key: String, _ value: String, in md: String) -> String {
        var lines = md.components(separatedBy: "\n")
        let end = lines.firstIndex { $0.hasPrefix("## ") } ?? lines.count
        if let i = lines[..<end].firstIndex(where: { $0.hasPrefix("\(key): ") }) {
            lines.remove(at: i)
            if i > 0, i < lines.count, lines[i - 1].isEmpty, lines[i].isEmpty { lines.remove(at: i) }
        }
        let value = value.replacingOccurrences(of: "\n", with: " ").trimmed
        if !value.isEmpty { lines.insert(contentsOf: ["", "\(key): \(value)"], at: min(1, lines.count)) }
        return lines.joined(separator: "\n")
    }

    /// "Sprecher 2" → "Anna" in the transcript and as owner in the summary. An existing name merges the two.
    public static func renamingSpeaker(_ old: String, to new: String, in md: String) -> String {
        let new = speakerName(new)
        guard !new.isEmpty, new != old else { return md }
        return md.replacingOccurrences(of: "**\(old):**", with: "**\(new):**")
            .replacingOccurrences(of: "· **\(old)**", with: "· **\(new)**")
            .replacingOccurrences(of: "] \(old): ", with: "] **\(new):** ")
    }

    static func speakerName(_ s: String) -> String { s.filter { !"*:\n".contains($0) }.trimmed }

    /// Ticks or unticks one to-do, given its whole line as shown.
    public static func togglingTodo(_ line: String, in md: String) -> String {
        guard let r = range("Zusammenfassung", in: md) else { return md }
        let new = line.hasPrefix("- [x] ") ? "- [ ] " + line.dropFirst(6) : "- [x] " + line.dropFirst(6)
        var lines = md[r].components(separatedBy: "\n")
        guard let i = lines.firstIndex(of: line) else { return md }
        lines[i] = new
        return md.replacingCharacters(in: r, with: lines.joined(separator: "\n"))
    }
}

/// Words that steer whisper's spelling.
public enum Vocabulary {
    /// One term per line or comma separated; "#" starts a comment.
    public static func terms(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.components(separatedBy: "#")[0] }
            .flatMap { $0.components(separatedBy: ",") }
            .map(\.trimmed).filter { !$0.isEmpty }
    }

    /// Own terms first, then attendees. More than 12 names stay out: long lists make whisper invent subtitle credits.
    public static func prompt(own: [String], attendees: [String]) -> String {
        var seen = Set<String>()
        return (own + (attendees.count <= 12 ? attendees : [])).filter { seen.insert($0.lowercased()).inserted }.joined(separator: ", ")
    }
}
