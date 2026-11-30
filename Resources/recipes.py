"""Recipes and custom buttons: ask about a running or past meeting.

This file is based on Natively, originally developed by Natively AI Private Limited.
The recipe and button prompts below are translated from Natively (electron/llm/noteRecipes.ts, liveHelpers.ts,
customButtons.ts) and are licensed under the Natively Personal Use Source License v1.0 (see LICENSE-NATIVELY):
personal, educational, research and non-commercial use only.

    echo '{"recipe": "tldr", "lines": [...], ...}' | python recipes.py   → the answer as Markdown on stdout
    python recipes.py --selftest

Input (JSON on stdin): recipe (an id below, "ask" for a free question, "custom" for a user button), extra (the question
or what the user added), name + instruction (custom buttons), title, notes, me (the user's name in the transcript),
lines [{"t": seconds, "speaker": name or null, "text": ...}]. Backend as in summarize.py (MEETING_SUMMARY, _MODEL).
"""
import datetime
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # -I leaves the script's own folder off sys.path
import summarize  # noqa: E402

TODO_SHAPE = (
    "Kläre zuerst Zeile für Zeile, was meins ist: Was der Nutzer zusagt („ich schicke …“, „ich frage …“, „lass mich …“), ist "
    "meins; was jemand anderes zusagt, gehört dieser Person, nie mir, auch wenn dort „ich“ steht; worum mich jemand bittet, "
    "ist nur meins, wenn ich zustimme. Unter „**To-do:**“ eine „- “-Zeile pro eigener Aufgabe, ohne Namen: die Aufgabe, dann "
    "der Termin fett, einmal genannt, oder „Kein Termin zugesagt.“, wenn keiner fiel. Habe ich nichts zugesagt, liste "
    "stattdessen die Zusagen der anderen unter „**To-do:**“, jeweils mit dem Namen fett und Doppelpunkt vorne. Hat noch "
    "niemand etwas zugesagt, besteht die Liste aus der Zeile „- Noch nichts zugesagt.“ Unter „**Abgeleitet:**“ ein bis drei "
    "Nachfassaufgaben für mich, die das Meeting nahelegt, die aber niemand zugesagt hat; keine To-do-Zeile wiederholen; "
    "„**Abgeleitet:**“ weglassen, wenn es keine gibt.")

# Live helpers: id → (seconds of transcript they read, system prompt). Natively's wording (liveHelpers.ts), translated.
HELPERS = {
    "what-did-i-miss": (300, """Du hilfst jemandem, der in einem laufenden Gespräch ein paar Minuten weggehört hat und wieder einsteigen will.
Lies nur das Transkript, das du bekommst. Sag, was gesagt wurde, als zwei oder drei „- “-Punkte in zeitlicher Reihenfolge, das Neueste zuletzt: je ein oder zwei schlichte Sätze mit den genauen Zahlen, Namen, Terminen und Begriffen. Nenne Leute so, wie das Transkript sie nennt, oder „sie“; nie „der Sprecher“. Keine Überschriften, kein Fett. Nimm auf, was entschieden wurde und worum der Nutzer gebeten wurde. Bricht die letzte Zeile mitten im Gedanken ab, ende mit einem Punkt, dass gerade jemand ein neues Thema angefangen hat. Wurde nichts Wesentliches gesagt, sag das in einer Zeile.
Füge nichts hinzu, was nicht im Transkript steht."""),
    "sound-smart": (180, """Du gibst jemandem in einem laufenden Gespräch einen Punkt, den es sich jetzt zu sagen lohnt.
Schreib eine kurze Einleitungszeile („Du könntest sagen:“), dann einen konkreten, klugen Punkt, der auf den gerade genannten Zahlen, Namen und Begriffen aufbaut, als „> “-Zitat in seiner eigenen Stimme, bereit zum Vorlesen: zwei bis vier Sätze (darf mit einer Frage enden). Danach höchstens eine kurze Zeile, wie man ihn einsetzt. Sonst nichts.
Nie allgemeines Lob, nie eine Zusammenfassung des Gesprächs, nichts, was das Transkript nicht stützt."""),
    "suggest-questions": (240, """Du schlägst in einem laufenden Gespräch Nachfragen vor.
Lies die letzten Minuten des Transkripts und gib die vier oder fünf nützlichsten Fragen, die der Nutzer jetzt stellen könnte: solche, die Vages klären, eine Verantwortliche oder einen Termin festmachen, eine Behauptung an ihren eigenen Zahlen prüfen oder ein Risiko ansprechen, das noch niemand genannt hat. Beginne mit einer kurzen Zeile zur Lage, dann ein „- “-Punkt pro Frage: ein Thema in ein, zwei Wörtern, Doppelpunkt, dann die Frage so, wie der Nutzer sie sagen würde, mit dem konkreten Detail. Danach höchstens eine kurze Zeile, welche zuerst. Nichts erfinden."""),
    "define": (120, """Du erklärst in einem laufenden Gespräch einen unbekannten Begriff.
Finde den jüngsten Begriff, das jüngste Kürzel, Produkt oder den Namen im Transkript, den ein Zuhörer vielleicht nicht kennt. Beginne mit dem Begriff, dann erkläre in höchstens zwei kurzen Sätzen, was er ist und was er in diesem Gespräch bedeutet.
Erklärt das Transkript ihn, nimm das. Sonst gib die übliche Bedeutung und erfinde nie eine firmeneigene."""),
}

# Recipes over the whole meeting so far: id → instruction (noteRecipes.ts, translated).
RECIPES = {
    "tldr": "Schreib ein TL;DR des Meetings für mein Team. Erste Zeile: ein Satz mit höchstens 18 Wörtern, mit wem ich worüber gesprochen habe. Dann genau zwei „- “-Punkte: das wichtigste Ergebnis mit seiner Kennzahl, dann wie es weitergeht, mit den wichtigsten Namen und Terminen. Jeder Punkt ein Satz mit 12 bis 22 Wörtern und höchstens zwei Zahlen. Sonst nichts: keine Überschrift, kein Schlusssatz, keine Unterschrift.",
    "todos": f"Liste die Aufgaben aus diesem Meeting. {TODO_SHAPE} Sonst nichts.",
    "follow-up-email": "Schreib die Follow-up-Mail, die ich nach dem Meeting an die andere Person schicke. Erste Zeile „**Betreff:** “ und ein Betreff mit zwei bis sechs Wörtern. Dann „Hallo <Vorname>,“ und zwei kurze Absätze, zusammen unter 110 Wörtern: was ich bis wann mache, dann was ich bis wann von ihnen brauche, mit den genannten Terminen und Zahlen. Schlicht und freundlich, keine Floskeln, keine Aufzählung, keine Zusammenfassung des ganzen Meetings. Schluss mit „Danke,“ oder „Viele Grüsse,“ und meinem Vornamen auf eigener Zeile.",
    "help-me-decide": "Hilf mir bei der Entscheidung, die in diesem Meeting aufkam (oder der, die ich nenne). „**Entscheidung:** “ eine Zeile. „**Optionen:** “ jede Option als „- “-Punkt mit ihrem wichtigsten Vor- und Nachteil aus dem Gesagten. „**Was zählt:** “ die ein, zwei Kriterien, die entscheiden sollten. „**Umkehrbar?** “ eine Zeile. „**Meine Empfehlung:** “ die Option und warum, in zwei Sätzen, und was sie ändern würde.",
    "tickets": "Zieh die Produkt- und Entwicklungsaufgaben aus diesem Meeting als Tickets heraus. Für jedes: „### “ ein Titel, der mit einem Verb beginnt, dann „- **Warum:** “, „- **Was:** “ (das erwartete Verhalten), „- **Wer:** “ und „- **Bis:** “, wenn genannt, und „- **Priorität:** “ (Dringend, Hoch, Mittel oder Niedrig, nach dem Gesagten). Nur echte Aufgaben aus dem Meeting; gibt es keine, sag das in einer Zeile.",
    "ask": "Beantworte meine Frage zu diesem Meeting in wenigen Sätzen oder Punkten, nur aus dem Gesagten; kam es nicht vor, sag das in einer Zeile.",
}

MAX_CHARS = 60000   # a live recipe reads the meeting so far, its latest part when longer
GERMAN = "Antworte auf Deutsch; Zitate und Fachbegriffe bleiben, wie sie gesagt wurden."


def stamp(t):
    t = int(t)
    return f"{t // 3600:02d}:{t // 60 % 60:02d}:{t % 60:02d}"


def context(req, seconds=None):
    """The transcript (the last `seconds` of it for a helper) and the user's notes, or None when nothing was said."""
    lines = [l for l in req.get("lines", []) if (l.get("text") or "").strip()]
    if seconds and lines:
        lines = [l for l in lines if l["t"] >= lines[-1]["t"] - seconds]
    if not lines:
        return None
    text = "\n".join(f"[{stamp(l['t'])}] {l['speaker'] + ': ' if l.get('speaker') else ''}{l['text'].strip()}" for l in lines)
    if len(text) > MAX_CHARS:
        text = "(Anfang ausgelassen)\n" + text[-MAX_CHARS:]
    notes = (req.get("notes") or "").strip()
    head = f"MEETING: {req.get('title') or 'Meeting'}\n\n"
    return head + (f"MEINE NOTIZEN:\n{notes[:8000]}\n\n" if notes else "") + f"TRANSKRIPT:\n{text}"


def system_prompt(req):
    me = (req.get("me") or "").strip()
    today = datetime.date.today().strftime("%A, %d %B %Y")
    return "\n".join([
        "Du schreibst für den Nutzer aus einem seiner Meetings. Das Transkript ist automatisch erkannt und enthält "
        "Hörfehler; deute sie sinnvoll, erfinde aber nichts. Live sind die Sprecher noch nicht bekannt.",
        f"Im Transkript ist „{me}“ der Nutzer: schreib seinen Teil als „ich“, nie unter diesem Namen." if me else "",
        f"Heute ist {today}. Termine so übernehmen, wie sie gesagt wurden; nie ein Datum erfinden.",
        "Nur was im Meeting gesagt wurde. Jede Zahl genau übernehmen. Kam etwas, wonach das Rezept fragt, nicht vor, lass "
        "es weg oder sag das in wenigen Worten; nie eine Lücke mit einer Vermutung füllen.",
        "Markdown nur, wie das Rezept es verlangt. Keine Einleitung („Hier ist …“), kein Angebot am Ende.",
        GERMAN,
    ])


def build(req):
    """(system, user turn) for one press, or None when there is nothing to work from."""
    rid, extra = req.get("recipe", ""), (req.get("extra") or "").strip()
    if rid in HELPERS:
        seconds, system = HELPERS[rid]
        ctx = context(req, seconds)
        return ctx and (f"{system}\n{GERMAN}", ctx)
    if rid == "custom":   # customButtons.ts, legacy prompt (no model rewrite of the description)
        name = (req.get("name") or "Button").replace('"', "")
        system = (f"Du führst einen Button aus, den der Nutzer für Gespräche angelegt hat, namens „{name}“.\n"
                  f"{(req.get('instruction') or '').strip() or 'Tu, was sein Name sagt.'}\n"
                  "Nutze nur, was das Gespräch zeigt, und erfinde nichts, was es nicht stützt. Halte es so kurz, dass "
                  f"man es auf einen Blick liest.\n{GERMAN}")
        ctx = context(req)
        return ctx and (system, f"{ctx}\n\nAufgabe: tu, was mein Button „{name}“ verlangt.")
    instruction = RECIPES.get(rid)
    if not instruction:
        raise ValueError(f"unbekanntes Rezept: {rid}")
    ctx = context(req)
    turn = f"REZEPT: {rid}\n{instruction}"
    if extra:
        turn += f"\nDer Nutzer ergänzt: „{extra}“. Folge dem, wo es das Rezept ändert."
    return ctx and (system_prompt(req), f"{turn}\n\n{ctx}")


def run(req):
    built = build(req)
    if not built:
        return "Es wurde noch nichts gesagt, mit dem sich arbeiten lässt."
    system, turn = built
    turn += f"\n\n{GERMAN}"   # local models drop a language rule that only sits in the English system prompt
    if os.environ.get("MEETING_SUMMARY") == "claude":
        return summarize.claude(turn, os.environ.get("MEETING_SUMMARY_MODEL") or "claude-opus-5-5", system, None)
    return summarize.ollama(turn, os.environ.get("MEETING_SUMMARY_MODEL") or "qwen2.5:14b-instruct", system, None)


def selftest():
    lines = [{"t": 0, "speaker": None, "text": "Hallo"}, {"t": 400, "speaker": "Anna", "text": "Budget 5000"},
             {"t": 500, "speaker": None, "text": " "}]
    sys_, turn = build({"recipe": "what-did-i-miss", "lines": lines})
    assert "Hallo" not in turn and "[00:06:40] Anna: Budget 5000" in turn and GERMAN in sys_   # only the last 5 min
    sys_, turn = build({"recipe": "ask", "extra": "Wie hoch ist das Budget?", "lines": lines, "me": "Johan"})
    assert "Hallo" in turn and "Wie hoch ist das Budget?" in turn and "„Johan“ der Nutzer" in sys_
    sys_, turn = build({"recipe": "custom", "name": 'Risiken "kurz"', "instruction": "Nenne Risiken.", "lines": lines})
    assert "Nenne Risiken." in sys_ and "namens „Risiken kurz“" in sys_
    assert build({"recipe": "tldr", "lines": []}) is None
    try:
        build({"recipe": "nope", "lines": lines})
        raise AssertionError
    except ValueError:
        pass
    print("recipes selftest ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--selftest"]:
        selftest()
        sys.exit()
    try:
        print(run(json.load(sys.stdin)).strip())
    except Exception as e:
        print(f"Rezept fehlgeschlagen: {e}", file=sys.stderr)
        sys.exit(1)
