import Foundation
import Testing
@testable import MeetingCore

// The first groups repeat the self-tests of engine.py, diarize.py, summarize.py and recipes.py: same input, same output.

@Suite struct WhisperTextTests {
    func scrub(_ s: String, _ lang: String = "de") -> [String] { WhisperText.scrub([Segment(0, 1, s)], language: lang).map(\.text) }

    @Test func gluesSplitWords() {
        #expect(WhisperText.glue([Segment(0, 1, " Aus dem Pilotpro"), Segment(1, 2, "jekt."), Segment(2, 3, " Gut."), Segment(3, 4, " ")])
            == [Segment(0, 2, "Aus dem Pilotprojekt."), Segment(2, 3, "Gut.")])
    }

    @Test func dropsInventedText() {
        #expect(scrub("Gut. Wir sehen uns im Video. Tschüss!") == ["Gut. Tschüss!"])
        #expect(scrub("Thanks for watching!") == [])
        #expect(scrub("Begriff: Okay, gut. *ding* Ja.") == ["Okay, gut. Ja."])
        #expect(scrub("*sad*") == [])
        #expect(scrub("Ich bin Stress. Thank you. Vielen Dank.") == ["Ich bin Stress. Vielen Dank."])
        #expect(scrub("Thank you.", "en") == ["Thank you."])
    }

    @Test func removesLoops() {
        #expect(WhisperText.unloop("Gut. Vercel, Begriff, Vercel, Begriff, Vercel, Begriff, Verde, ok?") == "Gut. Vercel, Begriff, Verde, ok?")
        #expect(WhisperText.unloop("So, the first thing, the first thing, the first thing. Ja.") == "So, the first thing. Ja.")
        #expect(WhisperText.unloop("Da. - I think it's good. - I think it's good.") == "Da. - I think it's good.")
        #expect(WhisperText.unloop("Ja. Ja. Ja. Nein, nein, nein.") == "Ja. Ja. Ja. Nein, nein, nein.")
        #expect(WhisperText.unloop("") == "")
    }

    @Test func packsAndSplits() {
        #expect(WhisperText.pack([("de", 5), ("de", 5), ("en", 5)]) == 2)
        #expect(WhisperText.pack([("de", 20), ("de", 10)]) == 1)
        #expect(WhisperText.pack([("de", 40)]) == 1)
        let parts = WhisperText.split([Segment(0, 2, "Hallo"), Segment(5.5, 7, "Welt"), Segment(7.1, 8, "!")], spans: [0...5, 5.25...9])
        #expect(parts == [[Segment(0, 2, "Hallo")], [Segment(0.25, 1.75, "Welt"), Segment(7.1 - 5.25, 2.75, "!")]])
        let j = WhisperText.join([[Float](repeating: 0, count: 100), [Float](repeating: 0, count: 50)], rate: 100)
        #expect(j.spans == [0...1, 1.3...1.8])
    }

    @Test func picksLanguage() {
        #expect(WhisperText.liveLanguage("pt", main: "de") == "de")
        #expect(WhisperText.liveLanguage("pt", main: "pt") == "pt")
        #expect(WhisperText.liveLanguage("en", main: "de") == "en")
        #expect(WhisperText.liveLanguage("sv", main: "de") == "de")
        #expect(WhisperText.isDoubtful("pt", score: -0.6) && !WhisperText.isDoubtful("en", score: -0.6) && !WhisperText.isDoubtful("de", score: -3))
    }
}

@Suite struct SplitterTests {
    /// Runs a pattern of (speaking, seconds) through the splitter in 256 ms chunks.
    func run(_ pattern: [(Bool, Double)]) -> [Range<Int>] {
        var s = SpeechSplitter(), out: [Range<Int>] = []
        for (on, sec) in pattern {
            for _ in 0..<Int((sec / 0.256).rounded()) { if let r = s.feed(on ? 0.9 : 0.05, count: 4096) { out.append(r) } }
        }
        if let r = s.finish() { out.append(r) }
        return out
    }

    @Test func splitsAtPauses() {
        let r = run([(false, 1), (true, 3), (false, 1), (true, 2), (false, 1)])
        #expect(r.count == 2)
        #expect(r[0].lowerBound < 16000 && r[0].upperBound > 4 * 16000 - 4096)
        #expect(r[0].upperBound <= r[1].lowerBound)
    }

    @Test func shortPauseStaysOneUtterance() { #expect(run([(true, 2), (false, 0.256), (true, 2)]).count == 1) }

    @Test func cutsEndlessSpeechWithoutLosingAudio() {
        let r = run([(true, 60)])
        #expect(r.count == 3)
        #expect(zip(r, r.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        #expect(r.allSatisfy { $0.count <= 26 * 16000 })
    }

    @Test func silenceGivesNothing() { #expect(run([(false, 10)]).isEmpty) }
}

@Suite struct SpeakerTests {
    typealias S = Speakers
    let voices: [String: [Float]] = ["A": [1, 0, 0], "B": [0, 1, 0], "C": [0.9, 0.1, 0], "D": [0, 0, 1], "E": [0.95, 0, 0.05], "F": [0.6, 0, 0.8]]
    func turn(_ a: Double, _ b: Double, _ s: String, _ v: [Float]? = nil) -> Turn { Turn(a, b, s, voice: S.unit(v ?? voices[s]!)) }

    @Test func labelsByOverlap() {
        let segs = [Segment(0, 4, "Guten Morgen."), Segment(4, 7.5, "Hallo zusammen."), Segment(7.5, 9, "Und weiter."), Segment(62.25, 65, "Thanks.")]
        let turns = [Turn(0, 4.2, "7"), Turn(4.2, 9, "3"), Turn(61, 66, "7")]
        let l = S.assign(segs, turns)
        #expect(l.map(\.speaker) == ["7", "3", "3", "7"])
        #expect(MeetingFile.transcript(S.render(l, myName: "Ich")) == "[00:00:00] **Sprecher 1:** Guten Morgen.  \n[00:00:04] **Sprecher 2:** Hallo zusammen. Und weiter.  \n[00:01:02] **Sprecher 1:** Thanks.  ")
        #expect(S.assign([Segment(100, 101, "x")], turns)[0].speaker == "7")
        #expect(S.assign([Segment(0, 1, "x")], [])[0].speaker == nil)
        #expect(S.render([(0, "5", "Hi."), (2, S.me, "Hallo."), (4, "6", "Ok.")], myName: "Johan").map(\.speaker) == ["Sprecher 1", "Johan", "Sprecher 2"])
        #expect(S.render([(0, "5", "Hi."), (2, "5", "Du.")], myName: "x").map(\.speaker) == [nil])   // one voice: no labels
    }

    @Test func startsNewLines() {
        let talk = stride(from: 0.0, to: 40, by: 4).map { (start: $0, speaker: Optional("0"), text: "Kurz.") }
        #expect(S.render(talk, myName: "").map(\.start) == [0, 16, 32])
    }

    @Test func foldsFragments() {
        let t = [turn(0, 30, "A"), turn(30, 60, "B"), turn(60, 62, "C"), turn(62, 62.3, "D"), turn(62.3, 90, "B"), turn(90, 120, "E")]
        #expect(S.absorb(t).map(\.speaker) == ["A", "B", "A", "B", "B", "A"])
        let t3 = [turn(0, 30, "A"), turn(30, 60, "B"), turn(60, 90, "F")]
        #expect(S.absorb(t3).map(\.speaker) == ["A", "B", "F"])
        #expect(S.absorb(t3, maxSpeakers: 2).map(\.speaker) == ["A", "B", "A"])
        #expect(S.absorb(t3, maxSpeakers: 5).map(\.speaker) == ["A", "B", "F"])
        #expect(S.absorb([]) == [])
        let short = [Turn(0, 6, "A"), Turn(6, 15, "B"), Turn(15, 21, "A"), Turn(21, 22, "C")]   // 1 s is a fragment here too
        #expect(S.absorb(short).map(\.speaker).prefix(3) == ["A", "B", "A"] && Set(S.absorb(short).map(\.speaker)).count == 2)
    }

    @Test func findsMe() {
        let me = S.unit([0, 0.98, 0.2]), x: [Float] = [1, 0, 0]
        // clustering merged my voice into A's speaker: my long turn is still found, the short one stays
        #expect(S.markMe([turn(0, 30, "A"), turn(30, 60, "A", me), turn(60, 61, "A")], voice: me).map(\.speaker) == ["A", S.me, "A"])
        let t = [turn(0, 30, "M", me), turn(30, 30.5, "M", x), turn(31, 60, "M", me), turn(60, 60.5, "M", x), turn(61, 90, "X", x), turn(90, 90.5, "M", x)]
        #expect(S.markMe(t, voice: me).map(\.speaker) == [S.me, S.me, S.me, S.me, "X", "M"])
        #expect(S.markMe(t, voice: nil) == t)
    }

    @Test func keepsSentencesWhole() {
        let cut = [Segment(0, 4, "to provide it to"), Segment(4.2, 5, "an people."), Segment(5.5, 7, "Next one.")]
        #expect(S.sentences(cut) == [Segment(0, 5, "to provide it to an people."), Segment(5.5, 7, "Next one.")])
        #expect(S.sentences([Segment(0, 15, "a"), Segment(15.5, 30, "b.")]).count == 2)
    }
}

@Suite struct FileTests {
    let md = "# Meeting x\n\n## Zusammenfassung\n\nKurz.\n\n### To-dos\n\n- [ ] A\n\n## Transcript\n\n[00:00:01] **Johan:** Hallo.  \n[00:01:02] Sprecher 2: Ja.  \n[00:01:05] ohne Name  \n\n## Meine Notizen\n\nalt\n"

    @Test func readsSections() {
        #expect(MeetingFile.section("Zusammenfassung", in: md) == "Kurz.\n\n### To-dos\n\n- [ ] A")
        #expect(MeetingFile.section("Meine Notizen", in: md) == "alt")
        let l = MeetingFile.lines(md)
        #expect(l.map(\.speaker) == ["Johan", "Sprecher 2", nil] && l[1].start == 62 && l[0].text == "Hallo.")
    }

    @Test func replacesSections() {
        let new = MeetingFile.replacing("Meine Notizen", in: md, with: "neu\n## Punkt\nmehr")
        #expect(MeetingFile.section("Meine Notizen", in: new) == "neu\n### Punkt\nmehr")
        #expect(MeetingFile.lines(new).count == 3)
        #expect(!MeetingFile.replacing("Meine Notizen", in: md, with: " ").contains("Meine Notizen"))
        let s = MeetingFile.insertingSummary("Neu.", in: md)
        #expect(MeetingFile.section("Zusammenfassung", in: s) == "Neu." && !s.contains("Kurz.") && s.hasSuffix("alt\n"))
        #expect(s.range(of: "## Zusammenfassung")!.lowerBound < s.range(of: "## Transcript")!.lowerBound)
        let empty = "# M\n\n## Transcript\n\n## Meine Notizen\n\nx\n"
        #expect(MeetingFile.section("Transcript", in: empty) == "" && MeetingFile.section("Meine Notizen", in: empty) == "x")
    }

    @Test func roundTrips() {
        let lines = [Line(id: 0, start: 3, text: "Hallo.", speaker: "Anna"), Line(id: 1, start: 3725, text: "Ja: gut.")]
        let f = MeetingFile.build(stem: "2026-11-07_1400_x", audio: "audio/x.m4a", attendees: ["Anna", "Bob"], lines: lines, notes: "N")
        #expect(MeetingFile.lines(f) == lines)
        #expect(MeetingFile.header("Teilnehmer", in: f) == "Anna, Bob" && MeetingFile.header("Audio", in: f) == "audio/x.m4a")
        let relabeled = [Line(id: 0, start: 3, text: "Hallo.", speaker: "Bob")]
        let r = MeetingFile.replacingTranscript(in: f, with: relabeled)
        #expect(MeetingFile.lines(r) == relabeled && MeetingFile.section("Meine Notizen", in: r) == "N")
    }

    @Test func headers() {
        let p = MeetingFile.settingHeader("Projekt", "Alpha", in: md)
        #expect(MeetingFile.header("Projekt", in: p) == "Alpha")
        #expect(MeetingFile.header("Projekt", in: MeetingFile.settingHeader("Projekt", "Beta", in: p)) == "Beta")
        #expect(MeetingFile.settingHeader("Projekt", "", in: p) == md)
        #expect(MeetingFile.header("Projekt", in: "# M\n\n## Meine Notizen\n\nProjekt: nein") == nil)
    }

    @Test func names() {
        #expect(MeetingFile.slug("Kunden-Call: Q4 ✓") == "Kunden-Call-Q4")
        #expect(MeetingFile.title(stem: "2026-11-07_1400_kundencall-a") == "kundencall a")
        #expect(MeetingFile.title(stem: "2026-11-07_1400") == nil)
        let d = MeetingFile.date(stem: "2026-11-07_1400")!
        #expect(MeetingFile.stem(date: d, title: "A b") == "2026-11-07_1400_A-b")
    }

    @Test func renamesSpeakers() {
        let r = MeetingFile.renamingSpeaker("Sprecher 2", to: "An*na:", in: md)
        #expect(MeetingFile.lines(r)[1].speaker == "Anna")
        #expect(MeetingFile.renamingSpeaker("Johan", to: "  ", in: md) == md)
    }

    @Test func togglesTodos() {
        let on = MeetingFile.togglingTodo("- [ ] A", in: md)
        #expect(on.contains("- [x] A") && MeetingFile.togglingTodo("- [x] A", in: on) == md)
    }

    @Test func vocabulary() {
        #expect(Vocabulary.terms("# Kopf\nOpenTwin, Wispr\n  Johan # ich\n\n") == ["OpenTwin", "Wispr", "Johan"])
        #expect(Vocabulary.prompt(own: ["Anna", "X"], attendees: ["anna", "Bob"]) == "Anna, X, Bob")
        #expect(Vocabulary.prompt(own: ["X"], attendees: (0...12).map { "P\($0)" }) == "X")
    }

    @Test func wavSurvivesACrash() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let w = try WavFile(creating: url)
        let tone = (0..<1000).map { Float($0) / 2000 }
        try w.append(tone); try w.append(tone)
        let back = try w.read(1000..<5000)
        #expect(back.count == 1000 && zip(back, tone).allSatisfy { abs($0 - $1) < 0.001 })
        let again = try WavFile(opening: url)   // never closed: the header still says 0 samples
        #expect(again.count == 2000)
        #expect(try Data(contentsOf: url)[40..<44] == Data([0xA0, 0x0F, 0, 0]))
    }
}

@Suite struct SummaryTests {
    @Test func rendersMarkdown() {
        var s = Summary(title: "Kickoff", summary: "Kurz.", decisions: [.init(text: "Wir bauen X", at: "00:00:05")],
                        todos: [.init(text: "Mail schicken", owner: "Ich", at: "bogus")])
        #expect(s.markdown == "Kurz.\n\n### Entscheidungen\n\n- Wir bauen X `00:00:05`\n\n### To-dos\n\n- [ ] Mail schicken · **Ich**")
        s.todos = [.init(text: "T", due: "bis Freitag", at: "03:53")]
        #expect(s.markdown.hasSuffix("- [ ] T · bis Freitag `00:03:53`"))
    }

    @Test func promptFollowsLanguage() {
        #expect(Summary.system(.en).contains("Schreibe auf Englisch. Knapp") && !Summary.system(.en).contains("Schreibe auf Deutsch"))
    }

    @Test func claudeRequest() throws {
        let r = try Claude(key: " k \n").request("S", "U", schema: true)
        let body = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
        #expect(r.value(forHTTPHeaderField: "x-api-key") == "k" && body["model"] as? String == Claude.defaultModel)
        let format = (body["output_config"] as! [String: Any])["format"] as! [String: Any]
        #expect(((format["schema"] as! [String: Any])["required"] as! [String]).count == 7)
    }

    @Test func claudeResponse() throws {
        func parse(_ s: String, _ code: Int = 200) throws -> String { try Claude.parse(Data(s.utf8), status: code) }
        #expect(try parse(#"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"Hallo"}]}"#) == "Hallo")
        #expect(throws: Claude.Failure.refused) { try parse(#"{"stop_reason":"refusal","content":[]}"#) }
        #expect(throws: Claude.Failure.schema) { try parse(#"{"stop_reason":"schema_enforcement_failed","content":[]}"#) }
        #expect(throws: Claude.Failure.badKey) { try parse("{}", 401) }
        #expect(throws: Claude.Failure.http(400, "x")) { try parse(#"{"error":{"message":"x"}}"#, 400) }
    }
}

@Suite struct RecipeTests {
    let lines = [Line(id: 0, start: 0, text: "Hallo"), Line(id: 1, start: 400, text: "Budget 5000", speaker: "Anna"), Line(id: 2, start: 500, text: " ")]

    @Test func liveHelperReadsOnlyTheLastMinutes() {
        let p = Recipe.live[0].build(lines: lines, title: "", notes: "", me: "")!
        #expect(!p.user.contains("Hallo") && p.user.contains("[00:06:40] Anna: Budget 5000") && p.system.contains(Recipe.rule(.meeting)))
    }

    @Test func freeQuestion() {
        let p = Recipe.ask.build(lines: lines, title: "", notes: "", me: "Johan", extra: "Wie hoch ist das Budget?")!
        #expect(p.user.contains("Hallo") && p.user.contains("Wie hoch ist das Budget?") && p.system.contains("„Johan“ der Nutzer"))
        #expect(Recipe.ask.build(lines: [], title: "", notes: "", me: "") == nil)
    }

    @Test func customButtons() {
        let b = Recipe.parseButtons("Risiken: Nenne Risiken: kurz\nkaputt\n : leer\n")
        #expect(b.map(\.label) == ["Risiken"])
        #expect(b[0].build(lines: lines, title: "", notes: "", me: "")!.system.contains("Nenne Risiken: kurz"))
    }
}
