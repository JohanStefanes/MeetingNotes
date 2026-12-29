import MeetingCore
import SwiftUI

/// Summaries and questions through the Claude API.
@MainActor @Observable
final class Assistant {
    static let shared = Assistant()
    struct Answer: Identifiable { let id = UUID(); let question: String; var text = "", failed = false, done = false }
    private(set) var answers: [String: [Answer]] = [:]   // by meeting, until the app quits
    private(set) var hasKey = !Keychain.claudeKey.isEmpty

    func setKey(_ key: String) {
        Keychain.claudeKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        hasKey = !Keychain.claudeKey.isEmpty
    }

    private var claude: Claude { Claude(key: Keychain.claudeKey, model: Prefs.model) }

    func summarize(_ id: String) async {
        guard hasKey, let m = Library.shared[id], !m.lines.isEmpty else { return }
        let session = Session.shared
        guard session.stages[id] == nil else { return }
        session.setStage(.summarizing, id)
        defer { session.setStage(nil, id) }
        let background = BackgroundTime()
        defer { background.end() }
        let transcript = m.lines.map { "[\(MeetingFile.stamp($0.start))] \($0.speaker.map { $0 + ": " } ?? "")\($0.text)" }.joined(separator: "\n")
        do {
            let s = try await claude.summary(system: Summary.system(Prefs.output), user: Summary.prompt(title: m.title ?? "Meeting", transcript: transcript, notes: m.notes))
            Library.shared.saveSummary(s, for: id)
        } catch { session.error = "No summary: \(error.localizedDescription)" }
    }

    func ask(_ recipe: Recipe, about id: String, title: String, lines: [Line], notes: String, extra: String = "") async {
        guard let p = recipe.build(lines: lines, title: title, notes: notes, me: Prefs.myName, extra: extra, language: Prefs.output) else { return }
        let a = Answer(question: extra.nonEmpty ?? recipe.label)
        answers[id, default: []].append(a)
        do { finish(a.id, id, try await claude.text(system: p.system, user: p.user), failed: false) }
        catch { finish(a.id, id, error.localizedDescription, failed: true) }
    }

    private func finish(_ answer: UUID, _ id: String, _ text: String, failed: Bool) {
        guard let i = answers[id]?.firstIndex(where: { $0.id == answer }) else { return }
        answers[id]![i].text = text; answers[id]![i].failed = failed; answers[id]![i].done = true
    }

    #if DEBUG
    func demo(_ id: String, _ question: String, _ text: String) { answers[id] = [Answer(question: question, text: text, done: true)]; hasKey = true }
    #endif
}
