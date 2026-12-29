extension Summary {
    /// Same instructions as Resources/summarize.py.
    static let german = #"""
Du fasst Meeting-Transkripte zusammen. Das Transkript ist automatisch erkannt (whisper) und enthält Hörfehler;
deute sie sinnvoll, erfinde aber nichts. Schreibe auf Deutsch, knapp und konkret.
- title: kurzer, konkreter Titel für das Meeting (2 bis 6 Wörter), ohne Datum und ohne Anführungszeichen.
  Die App benennt damit Meetings, die beim Start keinen Namen bekommen haben.
- summary: 2 bis 4 Sätze, worum es ging und was herauskam. Das Wichtigste zuerst, mit den konkreten Zahlen, Beträgen
  und Fristen, die genannt wurden (z. B. Sparziele, Termine, Preise).
- decisions: nur, was in diesem Meeting entschieden oder vereinbart wurde, erkennbar an Zustimmung wie „machen wir
  so“, „probieren wir morgen“, „okay, dann …“. Als Ergebnis formuliert („Geschlossene Frontend-Issues bekommen das
  Label Alex“), nie als Vorgang. Keine Entscheidungen sind: Diskussionen („Es wird diskutiert/besprochen …“),
  Einschätzungen („wird wahrscheinlich nicht gehen“), Fragen. Mitteilungen über Dinge, die anderswo entschieden
  wurden (z. B. „X wurde eingestellt“), gehören in summary, nicht hierher.
- todos: konkrete Aufgaben, die jemand im Transkript zusagt („ich nehme heute Abend ein Beispiel auf“) oder
  bekommt. Nie aus einer Frage, einer Vermutung oder einem Nebensatz ableiten; lieber ein To-do zu wenig.
  Keine Empfehlungen an alle, keine Ankündigungen.
  owner = wer es übernimmt (Name oder Sprecher-Bezeichnung wie im Transkript), sonst leer.
  due = Termin, wie er genannt wurde, ohne „bis“ davor (z. B. „Freitag“, „20. November“), sonst leer.
- open_questions: nur Fragen, die im Meeting unbeantwortet blieben. Eine Frage, auf die jemand geantwortet hat,
  ist nicht offen.
- ideas: Ideen und Vorschläge, die genannt, aber nicht beschlossen wurden.
- issues: Probleme, Bugs, Risiken, die angesprochen wurden.
- at: Zeitstempel hh:mm:ss der Transkriptzeile, aus der der Punkt stammt.
- Namen: Spricht jemand „Sprecher N“ eindeutig mit Namen an oder nennt sich selbst, schreibe überall diesen Namen
  statt „Sprecher N“ (auch in owner). Sonst bleibt „Sprecher N“.
Jeder Punkt steht nur in einer Liste: Was beschlossen ist, ist keine Idee mehr; ein To-do wird nicht zusätzlich als
Entscheidung aufgeführt. Leere Listen sind in Ordnung. Die Notizen des Nutzers (falls vorhanden) zeigen, was ihm
wichtig war.
"""#

    public static func system(_ language: OutputLanguage) -> String {
        german.replacingOccurrences(of: "Schreibe auf Deutsch, knapp", with: "\(language.instruction) Knapp")
    }
}

/// Language of summaries and answers; the transcript always stays as spoken.
public enum OutputLanguage: String, CaseIterable, Codable, Sendable {
    case meeting, en, de, pt

    var instruction: String {
        switch self {
        case .meeting: "Schreibe in der Sprache, in der im Meeting am meisten gesprochen wurde (Schweizerdeutsch: Hochdeutsch)."
        case .en: "Schreibe auf Englisch."
        case .de: "Schreibe auf Deutsch."
        case .pt: "Schreibe auf brasilianischem Portugiesisch."
        }
    }
}
