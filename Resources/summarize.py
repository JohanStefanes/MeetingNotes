"""Meeting summary: decisions, to-dos with owners, open points, ideas, issues.

    python summarize.py meeting.md        → writes meeting.json and a "## Zusammenfassung" section into meeting.md
    python summarize.py --selftest

Backend (MEETING_SUMMARY): "ollama" (default, local and offline; starts `ollama serve` itself if it isn't running),
"claude" (Claude API via the anthropic SDK, needs credentials and `pip install anthropic` in the venv), "off".
MEETING_SUMMARY_MODEL overrides the model (default qwen2.5:14b-instruct / claude-opus-5-5).

The JSON is the structured form (every item has the transcript time it came from), meant for a later board/workflow
step; the Markdown section is rendered from it.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.request

OLLAMA = "http://127.0.0.1:11434"
STAMP = r"\d\d:\d\d:\d\d"
ITEM = {"type": "object", "additionalProperties": False, "required": ["text", "at"],
        "properties": {"text": {"type": "string"}, "at": {"type": "string", "description": "hh:mm:ss aus dem Transkript"}}}
TODO = {"type": "object", "additionalProperties": False, "required": ["text", "owner", "due", "at"],
        "properties": {"text": {"type": "string"}, "owner": {"type": "string", "description": "Name, oder leer"},
                       "due": {"type": "string", "description": "Termin wie gesagt, oder leer"}, "at": {"type": "string"}}}
SCHEMA = {"type": "object", "additionalProperties": False,
          "required": ["title", "summary", "decisions", "todos", "open_questions", "ideas", "issues"],
          "properties": {"title": {"type": "string", "description": "2 bis 6 Wörter"},
                         "summary": {"type": "string"},
                         "decisions": {"type": "array", "items": ITEM},
                         "todos": {"type": "array", "items": TODO},
                         "open_questions": {"type": "array", "items": ITEM},
                         "ideas": {"type": "array", "items": ITEM},
                         "issues": {"type": "array", "items": ITEM}}}
SYSTEM = """Du fasst Meeting-Transkripte zusammen. Das Transkript ist automatisch erkannt (whisper) und enthält Hörfehler;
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
wichtig war."""
HEADINGS = [("decisions", "Entscheidungen"), ("todos", "To-dos"), ("open_questions", "Offene Punkte"),
            ("ideas", "Ideen"), ("issues", "Probleme")]


def sections(md):
    """Transcript text and the user's notes from a meeting file."""
    transcript = re.search(r"\n## Transcript\n(.*?)(?=\n## |\Z)", md, re.S)
    notes = re.search(r"\n## Meine Notizen\n(.*?)(?=\n## |\Z)", md, re.S)
    clean = lambda m: m.group(1).replace("  \n", "\n").strip() if m else ""
    return clean(transcript), clean(notes)


CHUNK = 10000   # chars (~8 min of talk): a local 14B model only summarized the first minutes of a 38k-char meeting


def chunks(transcript, size=CHUNK):
    """Transcript → parts of whole lines, each at most about size chars."""
    out = [""]
    for line in transcript.splitlines():
        if out[-1] and len(out[-1]) + len(line) > size:
            out.append("")
        out[-1] += line + "\n"
    return [c.strip() for c in out]


def merge_prompt(title, parts):
    return (f"Meeting: {title}\n\nDas Meeting war zu lang für einen Durchgang. Hier sind die Zusammenfassungen seiner "
            "Abschnitte, in zeitlicher Reihenfolge, als JSON. Führe sie zu einer Zusammenfassung des ganzen Meetings "
            "zusammen: Doppeltes nur einmal, Zeitstempel unverändert übernehmen, nichts Neues hinzufügen. summary "
            "beschreibt das ganze Meeting, nicht nur den Anfang.\n\n"
            + "\n\n".join(f"<abschnitt>\n{json.dumps(p, ensure_ascii=False)}\n</abschnitt>" for p in parts))


def stamp(at):
    """Models write "03:53" for 00:03:53; render() only shows hh:mm:ss."""
    return f"00:{at}" if re.fullmatch(r"\d\d:\d\d", at or "") else at


def prompt(title, transcript, notes):
    p = f"Meeting: {title}\n\n<transkript>\n{transcript}\n</transkript>"
    return p + (f"\n\n<notizen>\n{notes}\n</notizen>" if notes else "")


def render(data):
    out = ["## Zusammenfassung", "", data.get("summary", "").strip()]
    for key, heading in HEADINGS:
        items = data.get(key) or []
        if not items:
            continue
        out += ["", f"### {heading}", ""]
        for it in items:
            at = f" `{stamp(it.get('at'))}`" if re.fullmatch(STAMP, stamp(it.get("at", ""))) else ""
            if key == "todos":
                due = re.sub(r"^bis\s+", "", it.get("due", "").strip(), flags=re.I)   # models still write "bis Freitag"
                extra = "".join([f" · **{it['owner']}**" if it.get("owner") else "", f" · bis {due}" if due else ""])
                out.append(f"- [ ] {it['text']}{extra}{at}")
            else:
                out.append(f"- {it['text']}{at}")
    return "\n".join(out).strip() + "\n"


def insert(md, section):
    """Put (or replace) the summary section right before the transcript."""
    md = re.sub(r"\n## Zusammenfassung\n.*?(?=\n## (?!#)|\Z)", "\n", md, flags=re.S)
    if "\n## Transcript\n" in md:
        return md.replace("\n## Transcript\n", f"\n{section}\n## Transcript\n", 1)
    return md.rstrip("\n") + "\n\n" + section


# ---------- backends ----------

def ollama(text, model, system=SYSTEM, schema=SCHEMA):
    """schema=None: plain text back (recipes.py)."""
    started = None
    try:
        urllib.request.urlopen(OLLAMA, timeout=2)
    except OSError:
        exe = shutil.which("ollama") or "/opt/homebrew/bin/ollama"
        started = subprocess.Popen([exe, "serve"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(60):
            try:
                urllib.request.urlopen(OLLAMA, timeout=1)
                break
            except OSError:
                time.sleep(0.5)
    try:
        body = {"model": model, "stream": False, "options": {"num_ctx": 32768, "temperature": 0.2},
                "messages": [{"role": "system", "content": system}, {"role": "user", "content": text}]}
        if schema:
            body["format"] = schema
        req = urllib.request.Request(f"{OLLAMA}/api/chat", data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
        content = json.loads(urllib.request.urlopen(req, timeout=1800).read())["message"]["content"]
        return json.loads(content) if schema else content
    finally:
        if started:
            started.terminate()   # frees the model's RAM again; we only started it for this summary


def claude(text, model, system=SYSTEM, schema=SCHEMA):
    import anthropic

    client = anthropic.Anthropic()
    config = {"effort": "medium"}
    if schema:
        config["format"] = {"type": "json_schema", "schema": schema}
    response = client.beta.messages.create(
        model=model,
        max_tokens=16000,
        betas=["server-side-fallback-2026-07-01"],
        fallbacks="default",   # a refused request is re-run on a fallback model instead of failing
        system=system,
        output_config=config,
        messages=[{"role": "user", "content": text}],
    )
    if response.stop_reason == "refusal":
        raise RuntimeError("Claude hat die Anfrage abgelehnt")
    content = next(b.text for b in response.content if b.type == "text")
    return json.loads(content) if schema else content


def summarize(md_path):
    backend = os.environ.get("MEETING_SUMMARY", "ollama")
    if backend == "off":
        return None
    with open(md_path, encoding="utf-8") as f:
        md = f.read()
    transcript, notes = sections(md)
    if len(transcript) < 200:   # a few words: nothing worth summarizing
        return None
    title = re.sub(r"^\d{4}-\d\d-\d\d_\d{4}_?", "", os.path.splitext(os.path.basename(md_path))[0]).replace("-", " ")
    title = title or "Meeting"
    if backend == "claude":
        ask = lambda text: claude(text, os.environ.get("MEETING_SUMMARY_MODEL", "claude-opus-5-5"))
    else:
        ask = lambda text: ollama(text, os.environ.get("MEETING_SUMMARY_MODEL", "qwen2.5:14b-instruct"))
    parts = chunks(transcript)
    if len(parts) == 1:
        data = ask(prompt(title, transcript, notes))
    else:
        data = ask(merge_prompt(title, [ask(prompt(title, c, notes)) for c in parts]))
    with open(os.path.splitext(md_path)[0] + ".json", "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
    with open(md_path, encoding="utf-8") as f:   # re-read: the app may have saved notes meanwhile
        md = f.read()
    with open(md_path, "w", encoding="utf-8") as f:
        f.write(insert(md, render(data)))
    return data


def selftest():
    assert chunks("a" * 6 + "\n" + "b" * 6 + "\n" + "c", size=10) == ["a" * 6, "b" * 6 + "\nc"]
    assert stamp("03:53") == "00:03:53" and stamp("01:02:03") == "01:02:03"
    md = ("# Meeting x\n\nAudio: a.wav\n\n## Transcript\n\n[00:00:01] **Ich:** Hallo.  \n[00:00:05] **Sprecher 1:** Ja.  \n"
          "\n## Meine Notizen\n\nwichtig\n")
    assert sections(md) == ("[00:00:01] **Ich:** Hallo.\n[00:00:05] **Sprecher 1:** Ja.", "wichtig")
    data = {"title": "Kickoff", "summary": "Kurz.", "decisions": [{"text": "Wir bauen X", "at": "00:00:05"}],
            "todos": [{"text": "Mail schicken", "owner": "Ich", "due": "", "at": "bogus"}],
            "open_questions": [], "ideas": [], "issues": []}
    section = render(data)
    assert "Kickoff" not in section   # the title only goes to the JSON (the app renames the file)
    assert SCHEMA["required"][0] == "title" and "title" in SCHEMA["properties"]
    assert section == ("## Zusammenfassung\n\nKurz.\n\n### Entscheidungen\n\n- Wir bauen X `00:00:05`\n\n"
                       "### To-dos\n\n- [ ] Mail schicken · **Ich**\n")
    todo = {"text": "T", "owner": "", "due": "bis Freitag", "at": ""}
    assert render(data | {"todos": [todo]}).endswith("- [ ] T · bis Freitag\n")   # no "bis bis"
    once = insert(md, section)
    assert once.index("## Zusammenfassung") < once.index("## Transcript") and once.endswith("wichtig\n")
    assert insert(once, render(data | {"summary": "Neu."})).count("## Zusammenfassung") == 1   # rerun replaces
    assert "Kurz." not in insert(once, render(data | {"summary": "Neu."}))
    print("summarize selftest ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--selftest"]:
        selftest()
        sys.exit()
    try:
        summarize(sys.argv[1])
    except Exception as e:   # the transcript is already saved; a missing summary must not fail the meeting
        print(f"Zusammenfassung übersprungen: {e}", file=sys.stderr)
        sys.exit(1)
