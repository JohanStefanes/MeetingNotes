import Foundation

// This file is based on Natively, originally developed by Natively AI Private Limited.
// The recipe and button prompts are translated from Natively and licensed under the Natively Personal Use Source
// License v1.0 (see LICENSE-NATIVELY): personal, educational, research and non-commercial use only.
// Port of Resources/recipes.py.

/// Questions about a running or past meeting.
public struct Recipe: Identifiable, Sendable, Equatable {
    public let id: String, label: String
    /// Live helpers only read the last seconds of a running meeting; nil reads all of it.
    public let seconds: Double?
    let text: String

    public static let live: [Recipe] = [
        Recipe(id: "what-did-i-miss", label: "What did I miss?", seconds: 300, text: #"""
Du hilfst jemandem, der in einem laufenden Gespräch ein paar Minuten weggehört hat und wieder einsteigen will.
Lies nur das Transkript, das du bekommst. Sag, was gesagt wurde, als zwei oder drei „- “-Punkte in zeitlicher Reihenfolge, das Neueste zuletzt: je ein oder zwei schlichte Sätze mit den genauen Zahlen, Namen, Terminen und Begriffen. Nenne Leute so, wie das Transkript sie nennt, oder „sie“; nie „der Sprecher“. Keine Überschriften, kein Fett. Nimm auf, was entschieden wurde und worum der Nutzer gebeten wurde. Bricht die letzte Zeile mitten im Gedanken ab, ende mit einem Punkt, dass gerade jemand ein neues Thema angefangen hat. Wurde nichts Wesentliches gesagt, sag das in einer Zeile.
Füge nichts hinzu, was nicht im Transkript steht.
"""#),
        Recipe(id: "suggest-questions", label: "Suggest questions", seconds: 240, text: #"""
Du schlägst in einem laufenden Gespräch Nachfragen vor.
Lies die letzten Minuten des Transkripts und gib die vier oder fünf nützlichsten Fragen, die der Nutzer jetzt stellen könnte: solche, die Vages klären, eine Verantwortliche oder einen Termin festmachen, eine Behauptung an ihren eigenen Zahlen prüfen oder ein Risiko ansprechen, das noch niemand genannt hat. Beginne mit einer kurzen Zeile zur Lage, dann ein „- “-Punkt pro Frage: ein Thema in ein, zwei Wörtern, Doppelpunkt, dann die Frage so, wie der Nutzer sie sagen würde, mit dem konkreten Detail. Danach höchstens eine kurze Zeile, welche zuerst. Nichts erfinden.
"""#),
        Recipe(id: "sound-smart", label: "What could I say?", seconds: 180, text: #"""
Du gibst jemandem in einem laufenden Gespräch einen Punkt, den es sich jetzt zu sagen lohnt.
Schreib eine kurze Einleitungszeile („Du könntest sagen:“), dann einen konkreten, klugen Punkt, der auf den gerade genannten Zahlen, Namen und Begriffen aufbaut, als „> “-Zitat in seiner eigenen Stimme, bereit zum Vorlesen: zwei bis vier Sätze (darf mit einer Frage enden). Danach höchstens eine kurze Zeile, wie man ihn einsetzt. Sonst nichts.
Nie allgemeines Lob, nie eine Zusammenfassung des Gesprächs, nichts, was das Transkript nicht stützt.
"""#),
        Recipe(id: "define", label: "Explain a term", seconds: 120, text: #"""
Du erklärst in einem laufenden Gespräch einen unbekannten Begriff.
Finde den jüngsten Begriff, das jüngste Kürzel, Produkt oder den Namen im Transkript, den ein Zuhörer vielleicht nicht kennt. Beginne mit dem Begriff, dann erkläre in höchstens zwei kurzen Sätzen, was er ist und was er in diesem Gespräch bedeutet.
Erklärt das Transkript ihn, nimm das. Sonst gib die übliche Bedeutung und erfinde nie eine firmeneigene.
"""#),
    ]

    public static let all: [Recipe] = [
        Recipe(id: "tldr", label: "TL;DR", seconds: nil, text: #"""
Schreib ein TL;DR des Meetings für mein Team. Erste Zeile: ein Satz mit höchstens 18 Wörtern, mit wem ich worüber gesprochen habe. Dann genau zwei „- “-Punkte: das wichtigste Ergebnis mit seiner Kennzahl, dann wie es weitergeht, mit den wichtigsten Namen und Terminen. Jeder Punkt ein Satz mit 12 bis 22 Wörtern und höchstens zwei Zahlen. Sonst nichts: keine Überschrift, kein Schlusssatz, keine Unterschrift.
"""#),
        Recipe(id: "todos", label: "My to-dos", seconds: nil, text: #"""
Liste die Aufgaben aus diesem Meeting. Kläre zuerst Zeile für Zeile, was meins ist: Was der Nutzer zusagt („ich schicke …“, „ich frage …“, „lass mich …“), ist meins; was jemand anderes zusagt, gehört dieser Person, nie mir, auch wenn dort „ich“ steht; worum mich jemand bittet, ist nur meins, wenn ich zustimme. Unter „**To-do:**“ eine „- “-Zeile pro eigener Aufgabe, ohne Namen: die Aufgabe, dann der Termin fett, einmal genannt, oder „Kein Termin zugesagt.“, wenn keiner fiel. Habe ich nichts zugesagt, liste stattdessen die Zusagen der anderen unter „**To-do:**“, jeweils mit dem Namen fett und Doppelpunkt vorne. Hat noch niemand etwas zugesagt, besteht die Liste aus der Zeile „- Noch nichts zugesagt.“ Unter „**Abgeleitet:**“ ein bis drei Nachfassaufgaben für mich, die das Meeting nahelegt, die aber niemand zugesagt hat; keine To-do-Zeile wiederholen; „**Abgeleitet:**“ weglassen, wenn es keine gibt. Sonst nichts.
"""#),
        Recipe(id: "follow-up-email", label: "Follow-up email", seconds: nil, text: #"""
Schreib die Follow-up-Mail, die ich nach dem Meeting an die andere Person schicke. Erste Zeile „**Betreff:** “ und ein Betreff mit zwei bis sechs Wörtern. Dann „Hallo <Vorname>,“ und zwei kurze Absätze, zusammen unter 110 Wörtern: was ich bis wann mache, dann was ich bis wann von ihnen brauche, mit den genannten Terminen und Zahlen. Schlicht und freundlich, keine Floskeln, keine Aufzählung, keine Zusammenfassung des ganzen Meetings. Schluss mit „Danke,“ oder „Viele Grüsse,“ und meinem Vornamen auf eigener Zeile.
"""#),
        Recipe(id: "help-me-decide", label: "Help me decide", seconds: nil, text: #"""
Hilf mir bei der Entscheidung, die in diesem Meeting aufkam (oder der, die ich nenne). „**Entscheidung:** “ eine Zeile. „**Optionen:** “ jede Option als „- “-Punkt mit ihrem wichtigsten Vor- und Nachteil aus dem Gesagten. „**Was zählt:** “ die ein, zwei Kriterien, die entscheiden sollten. „**Umkehrbar?** “ eine Zeile. „**Meine Empfehlung:** “ die Option und warum, in zwei Sätzen, und was sie ändern würde.
"""#),
        Recipe(id: "tickets", label: "Tickets", seconds: nil, text: #"""
Zieh die Produkt- und Entwicklungsaufgaben aus diesem Meeting als Tickets heraus. Für jedes: „### “ ein Titel, der mit einem Verb beginnt, dann „- **Warum:** “, „- **Was:** “ (das erwartete Verhalten), „- **Wer:** “ und „- **Bis:** “, wenn genannt, und „- **Priorität:** “ (Dringend, Hoch, Mittel oder Niedrig, nach dem Gesagten). Nur echte Aufgaben aus dem Meeting; gibt es keine, sag das in einer Zeile.
"""#),
    ]

    public static let ask = Recipe(id: "ask", label: "Question", seconds: nil, text: #"""
Beantworte meine Frage zu diesem Meeting in wenigen Sätzen oder Punkten, nur aus dem Gesagten; kam es nicht vor, sag das in einer Zeile.
"""#)

    /// A button of the user's own: "Name: instruction".
    public static func custom(_ name: String, _ instruction: String) -> Recipe {
        Recipe(id: "custom", label: name.replacingOccurrences(of: "\"", with: ""), seconds: nil, text: instruction)
    }

    /// One button per line; lines without a name or an instruction are ignored.
    public static func parseButtons(_ text: String) -> [Recipe] {
        text.components(separatedBy: "\n").compactMap { line in
            let p = line.split(separator: ":", maxSplits: 1).map { String($0).trimmed }
            return p.count == 2 && !p[0].isEmpty && !p[1].isEmpty ? custom(p[0], p[1]) : nil
        }
    }

    static func rule(_ l: OutputLanguage) -> String {
        "\(l.instruction) Das gilt auch für feste Überschriften und Wendungen aus dieser Anweisung. Zitate und Fachbegriffe bleiben, wie sie gesagt wurden."
    }

    /// System prompt and user turn, or nil when nothing was said yet. `limit` caps the transcript (its latest part wins).
    public func build(lines: [Line], title: String, notes: String, me: String, extra: String = "",
                      language: OutputLanguage = .meeting, limit: Int = 400_000, now: Date = Date()) -> (system: String, user: String)? {
        let rule = Self.rule(language)
        guard let context = context(lines, title, notes, limit) else { return nil }
        if seconds != nil { return ("\(text)\n\(rule)", "\(context)\n\n\(rule)") }
        if id == "custom" {
            return ("Du führst einen Button aus, den der Nutzer für Gespräche angelegt hat, namens „\(label)“.\n\(text)\nNutze nur, was das Gespräch zeigt, und erfinde nichts, was es nicht stützt. Halte es so kurz, dass man es auf einen Blick liest.\n\(rule)",
                    "\(context)\n\nAufgabe: tu, was mein Button „\(label)“ verlangt.\n\n\(rule)")
        }
        var turn = "REZEPT: \(id)\n\(text)"
        if !extra.trimmed.isEmpty { turn += "\nDer Nutzer ergänzt: „\(extra.trimmed)“. Folge dem, wo es das Rezept ändert." }
        return (Self.system(me: me.trimmed, now: now, rule: rule), "\(turn)\n\n\(context)\n\n\(rule)")
    }

    private static func system(me: String, now: Date, rule: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "de_CH"); f.dateFormat = "EEEE, d. MMMM yyyy"
        return [
            "Du schreibst für den Nutzer aus einem seiner Meetings. Das Transkript ist automatisch erkannt und enthält Hörfehler; deute sie sinnvoll, erfinde aber nichts. Live sind die Sprecher noch nicht bekannt.",
            me.isEmpty ? "" : "Im Transkript ist „\(me)“ der Nutzer: schreib seinen Teil als „ich“, nie unter diesem Namen.",
            "Heute ist \(f.string(from: now)). Termine so übernehmen, wie sie gesagt wurden; nie ein Datum erfinden.",
            "Nur was im Meeting gesagt wurde. Jede Zahl genau übernehmen. Kam etwas, wonach das Rezept fragt, nicht vor, lass es weg oder sag das in wenigen Worten; nie eine Lücke mit einer Vermutung füllen.",
            "Markdown nur, wie das Rezept es verlangt. Keine Einleitung („Hier ist …“), kein Angebot am Ende.",
            rule,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func context(_ lines: [Line], _ title: String, _ notes: String, _ limit: Int) -> String? {
        var said = lines.filter { !$0.text.trimmed.isEmpty }
        if let seconds, let last = said.last { said = said.filter { $0.start >= last.start - seconds } }
        guard !said.isEmpty else { return nil }
        var text = said.map { "[\(MeetingFile.stamp($0.start))] \($0.speaker.map { $0 + ": " } ?? "")\($0.text)" }.joined(separator: "\n")
        if text.count > limit { text = "(Anfang ausgelassen)\n" + text.suffix(limit) }
        let n = String(notes.trimmed.prefix(min(8000, limit)))
        return "MEETING: \(title.isEmpty ? "Meeting" : title)\n\n" + (n.isEmpty ? "" : "MEINE NOTIZEN:\n\(n)\n\n") + "TRANSKRIPT:\n\(text)"
    }
}
