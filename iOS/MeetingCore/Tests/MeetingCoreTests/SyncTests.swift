import Foundation
import Testing
@testable import MeetingCore

final class Folders {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var phone: URL { root.appendingPathComponent("phone") }
    var cloud: URL { root.appendingPathComponent("cloud") }
    var mac: URL { root.appendingPathComponent("mac") }
    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult func sync(_ side: URL) throws -> FolderSync.Result {
        try FolderSync(local: side, remote: cloud, state: root.appendingPathComponent(side.lastPathComponent + ".state")).run()
    }
    func write(_ dir: URL, _ name: String, _ text: String, age: Double = 0) throws {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
    }
    func read(_ dir: URL, _ name: String) -> String? { try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) }
    func delete(_ dir: URL, _ name: String) throws { try FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }
}

@Suite struct SyncTests {
    let f = Folders()

    @Test func copiesBothWays() throws {
        try f.write(f.phone, "a.md", "A"); try f.write(f.phone, "shots/1/5.jpg", "J"); try f.write(f.phone, "audio/a.m4a", "big")
        try f.write(f.mac, "b.md", "B"); try f.write(f.mac, ".notes-1.md", "hidden"); try f.write(f.mac, "Wörterbuch.txt", "W")
        try f.sync(f.phone); try f.sync(f.mac)
        #expect(try f.sync(f.phone).changedLocally == ["Wörterbuch.txt", "b.md"])
        #expect(f.read(f.mac, "a.md") == "A" && f.read(f.mac, "shots/1/5.jpg") == "J" && f.read(f.phone, "b.md") == "B")
        #expect(f.read(f.cloud, "audio/a.m4a") == nil && f.read(f.cloud, ".notes-1.md") == nil)
        #expect(try f.sync(f.phone) == .init())   // nothing left to do
    }

    @Test func editsAndDeletionsTravel() throws {
        for n in ["a.md", "b.md", "c.md"] { try f.write(f.phone, n, "1") }
        try f.sync(f.phone); try f.sync(f.mac)
        try f.write(f.mac, "a.md", "2"); try f.delete(f.mac, "b.md")
        try f.sync(f.mac); try f.sync(f.phone)
        #expect(f.read(f.phone, "a.md") == "2" && f.read(f.phone, "b.md") == nil && f.read(f.phone, "c.md") == "1")
    }

    @Test func newerWinsAndTheOtherIsKept() throws {
        try f.write(f.phone, "a.md", "1"); try f.sync(f.phone); try f.sync(f.mac)
        try f.write(f.mac, "a.md", "mac", age: 60); try f.sync(f.mac)
        try f.write(f.phone, "a.md", "phone"); try f.sync(f.phone)
        #expect(f.read(f.phone, "a.md") == "phone" && f.read(f.cloud, "a.md") == "phone")
        let kept = try FileManager.default.contentsOfDirectory(atPath: f.phone.appendingPathComponent(".conflicts").path)
        #expect(kept.count == 1 && f.read(f.phone, ".conflicts/\(kept[0])") == "mac")
    }

    @Test func editBeatsDeletion() throws {
        for n in ["a.md", "b.md"] { try f.write(f.phone, n, "1") }
        try f.sync(f.phone); try f.sync(f.mac)
        try f.delete(f.mac, "a.md"); try f.sync(f.mac)
        try f.write(f.phone, "a.md", "edited"); try f.sync(f.phone); try f.sync(f.mac)
        #expect(f.read(f.mac, "a.md") == "edited")
    }

    @Test func emptiedCloudDeletesNothing() throws {
        for i in 0..<8 { try f.write(f.phone, "\(i).md", "x") }
        try f.sync(f.phone)
        try FileManager.default.removeItem(at: f.cloud)
        let r = try f.sync(f.phone)
        #expect(r.changedLocally == [] && r.sent == 8 && f.read(f.phone, "3.md") == "x")
    }

    @Test func undownloadedFileIsNotADeletion() throws {
        try f.write(f.phone, "a.md", "1"); try f.write(f.phone, "b.md", "1"); try f.sync(f.phone)
        try f.delete(f.cloud, "a.md"); try f.write(f.cloud, ".a.md.icloud", "")
        #expect(try f.sync(f.phone).waiting == 1)
        #expect(f.read(f.phone, "a.md") == "1")
    }
}

@Suite struct MeetingTests {
    @Test func readsAMeeting() {
        let md = MeetingFile.settingPhotos([Photo(time: 65, path: "shots/1/65.jpg")], in: "# Meeting x\n\nProjekt: P\n\n## Zusammenfassung\n\nKurz.\n\n### To-dos\n\n- [ ] A\n- [x] B\n\n## Transcript\n\n[00:00:01] **Anna:** Hallo Welt.  \n")
        let m = Meeting(stem: "2026-11-07_1400_Budget-Q4", content: md)
        #expect(m.id == "2026-11-07_1400" && m.title == "Budget Q4" && m.project == "P" && m.openTodos == 1 && m.preview == "Kurz.")
        #expect(m.photos == [Photo(time: 65, path: "shots/1/65.jpg")])
        #expect(m.matches("budget welt") && !m.matches("budget mars") && m.matches(""))
    }

    @Test func keepsNamesAfterRelabelling() {
        func l(_ t: Double, _ s: String) -> Line { Line(id: Int(t), start: t, text: "gleich lang", speaker: s) }
        let old = [l(0, "Anna"), l(10, "Bob"), l(20, "Anna"), l(30, "Sprecher 2")]
        let new = [l(0, "Sprecher 1"), l(10, "Sprecher 2"), l(20, "Sprecher 1"), l(30, "Sprecher 3")]
        #expect(Speakers.keepingNames(from: old, in: new).map(\.speaker) == ["Anna", "Bob", "Anna", "Sprecher 3"])
    }
}
