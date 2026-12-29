import Foundation

/// Structured summary, same JSON as the Mac app writes next to a meeting.
public struct Summary: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public var text: String, at: String
        public init(text: String, at: String = "") { (self.text, self.at) = (text, at) }
    }
    public struct Todo: Codable, Equatable, Sendable {
        public var text: String, owner: String, due: String, at: String
        public init(text: String, owner: String = "", due: String = "", at: String = "") {
            (self.text, self.owner, self.due, self.at) = (text, owner, due, at)
        }
    }
    public var title: String, summary: String
    public var decisions: [Item], todos: [Todo], open_questions: [Item], ideas: [Item], issues: [Item]

    public init(title: String, summary: String, decisions: [Item] = [], todos: [Todo] = [], open_questions: [Item] = [],
                ideas: [Item] = [], issues: [Item] = []) {
        (self.title, self.summary, self.decisions, self.todos) = (title, summary, decisions, todos)
        (self.open_questions, self.ideas, self.issues) = (open_questions, ideas, issues)
    }

    // MARK: Markdown

    public var markdown: String {
        var out = [summary.trimmed]
        func block(_ heading: String, _ lines: [String]) {
            if !lines.isEmpty { out += ["", "### \(heading)", ""] + lines }
        }
        func items(_ list: [Item]) -> [String] { list.map { "- \(Self.oneLine($0.text))\(Self.time($0.at))" } }
        block("Entscheidungen", items(decisions))
        block("To-dos", todos.map { t in
            let due = Pattern(#"^bis\s+"#, .caseInsensitive).replace(Self.oneLine(t.due), with: "")   // models still write "bis Freitag"
            let owner = Self.oneLine(t.owner)
            return "- [ ] \(Self.oneLine(t.text))\(owner.isEmpty ? "" : " · **\(owner)**")\(due.isEmpty ? "" : " · bis \(due)")\(Self.time(t.at))"
        })
        block("Offene Punkte", items(open_questions))
        block("Ideen", items(ideas))
        block("Probleme", items(issues))
        return out.joined(separator: "\n").trimmed
    }

    private static func oneLine(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: " ").trimmed }

    private static func time(_ at: String) -> String {
        let full = Pattern(#"^\d\d:\d\d$"#).matches(at) ? "00:\(at)" : at   // models write "03:53" for 00:03:53
        return Pattern(#"^\d\d:\d\d:\d\d$"#).matches(full) ? " `\(full)`" : ""
    }

    // MARK: prompts

    public static func prompt(title: String, transcript: String, notes: String) -> String {
        "Meeting: \(title)\n\n<transkript>\n\(transcript)\n</transkript>" + (notes.trimmed.isEmpty ? "" : "\n\n<notizen>\n\(notes)\n</notizen>")
    }

    public static func mergePrompt(title: String, parts: [Summary]) -> String {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = parts.compactMap { try? String(decoding: enc.encode($0), as: UTF8.self) }
        return "Meeting: \(title)\n\nDas Meeting war zu lang für einen Durchgang. Hier sind die Zusammenfassungen seiner Abschnitte, in zeitlicher Reihenfolge, als JSON. Führe sie zu einer Zusammenfassung des ganzen Meetings zusammen: Doppeltes nur einmal, Zeitstempel unverändert übernehmen, nichts Neues hinzufügen. summary beschreibt das ganze Meeting, nicht nur den Anfang.\n\n"
            + json.map { "<abschnitt>\n\($0)\n</abschnitt>" }.joined(separator: "\n\n")
    }

    /// Transcript → parts of whole lines, each at most about `size` characters.
    public static func chunks(_ transcript: String, size: Int) -> [String] {
        var out = [""]
        for line in transcript.components(separatedBy: "\n") {
            if !out[out.count - 1].isEmpty, out[out.count - 1].count + line.count > size { out.append("") }
            out[out.count - 1] += line + "\n"
        }
        return out.map(\.trimmed).filter { !$0.isEmpty }
    }

    /// JSON schema for structured outputs.
    static let schema: [String: any Sendable] = {
        let string: [String: any Sendable] = ["type": "string"]
        func described(_ d: String) -> [String: any Sendable] { ["type": "string", "description": d] }
        func object(_ p: [String: any Sendable]) -> [String: any Sendable] {
            ["type": "object", "additionalProperties": false, "required": p.keys.sorted(), "properties": p]
        }
        func list(_ o: [String: any Sendable]) -> [String: any Sendable] { ["type": "array", "items": o] }
        let item = object(["text": string, "at": described("hh:mm:ss aus dem Transkript")])
        let todo = object(["text": string, "owner": described("Name, oder leer"),
                           "due": described("Termin wie gesagt, oder leer"), "at": string])
        return object(["title": described("2 bis 6 Wörter"), "summary": string, "decisions": list(item), "todos": list(todo),
                       "open_questions": list(item), "ideas": list(item), "issues": list(item)])
    }()
}
