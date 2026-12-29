#if DEBUG
import MeetingCore
import SwiftUI

/// Invented meetings for screenshots: `-demo list|summary|transcript|ask|live|onboarding|settings`.
@MainActor enum Demo {
    static var screen: String? { UserDefaults.standard.string(forKey: "demo") }

    static func prepare() {
        guard let screen else { return }
        UserDefaults.standard.set(screen != "onboarding", forKey: "onboarded")
        UserDefaults.standard.set(false, forKey: "icloud")
        let folder = Library.shared.folder, now = Date.now
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "md" { try? FileManager.default.removeItem(at: f) }
        func add(_ title: String, _ ago: TimeInterval, project: String = "", _ lines: [Line], summary: String = "", notes: String = "") -> String {
            let stem = MeetingFile.stem(date: now.addingTimeInterval(-ago), title: title)
            var md = MeetingFile.build(stem: stem, audio: nil, lines: lines, notes: notes)
            if !summary.isEmpty { md = MeetingFile.insertingSummary(summary, in: md) }
            if !project.isEmpty { md = MeetingFile.settingHeader("Projekt", project, in: md) }
            try? Data(md.utf8).write(to: folder.appending(path: stem + ".md"))
            return String(stem.prefix(15))
        }
        let talk = [
            Line(id: 0, start: 3, text: "Thanks for coming over. Let's settle the kitchen today, the carpenter needs the drawings.", speaker: "Mia"),
            Line(id: 1, start: 12, text: "I measured again, the island can be 2.40 metres if we move the door.", speaker: "Tom"),
            Line(id: 2, start: 24, text: "Moving the door costs around 1,800. I would rather keep it and go for 2.10.", speaker: "Sprecher 3"),
            Line(id: 3, start: 38, text: "Agreed, 2.10 it is. Tom, can you send him the drawings by Friday?", speaker: "Mia"),
            Line(id: 4, start: 45, text: "Yes, I'll do that tomorrow evening.", speaker: "Tom"),
            Line(id: 5, start: 52, text: "Then only the worktop is open, oak or stone.", speaker: "Sprecher 3"),
        ]
        let id = add("Kitchen planning", 3600, project: "House", talk, summary: """
            The kitchen island will be 2.10 metres long and the door stays where it is, which saves about 1,800. The carpenter gets the drawings this week.

            ### Entscheidungen

            - The island is 2.10 metres long and the door stays `00:00:38`

            ### To-dos

            - [ ] Send the drawings to the carpenter · **Tom** · bis Friday `00:00:45`
            - [x] Measure the kitchen again · **Tom** `00:00:12`

            ### Offene Punkte

            - Worktop in oak or stone? `00:00:52`
            """, notes: "Ask about delivery times")
        _ = add("Coffee with Lea", 90000, [Line(id: 0, start: 2, text: "I start the new job in March, and until then I finally have time for the trip to Lisbon.")])
        _ = add("Parents evening", 4 * 86400, project: "School", [Line(id: 0, start: 2, text: "The class trip is in the second week of June.")], summary: "The class trip takes place in the second week of June. Parents bring cake for the summer party.\n\n### To-dos\n\n- [ ] Fill in the form for the class trip")
        _ = add("Garden project", 40 * 86400, project: "House", [Line(id: 0, start: 2, text: "We start with the hedge.")])
        Library.shared.refresh()
        Assistant.shared.demo(id, "What did we decide about the door?", "The door stays where it is. Moving it would have cost about 1,800, so you chose the shorter island of 2.10 metres instead.")
        switch screen {
        case "summary", "transcript", "ask": Session.shared.finished = id
        case "live":
            var j = Session.Job(id: "2030-01-01_1000", title: "Holiday planning", started: now)
            j.segments = [.init(2, 6, "So, two weeks in July, that works for everyone."), .init(7, 12, "The night train to Vienna leaves at 21:40, we should book soon."), .init(14, 19, "And then three days at the lake before we go back.")]
            Session.shared.demo(j, partial: "I can look for a house tonight, maybe")
        default: break
        }
    }
}
#endif
