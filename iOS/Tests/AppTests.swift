import AVFoundation
import MeetingCore
import Testing
@testable import MeetingNotes

@MainActor struct AppTests {
    private func temp(_ ext: String) -> URL { FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ext)") }

    /// Recording → m4a → back: nothing may get lost, since the WAV is deleted afterwards.
    @Test func audioRoundTrip() throws {
        let wav = try WavFile(creating: temp("wav"))
        for s in 0..<30 { try wav.append((0..<16000).map { 0.3 * sin(Float(s * 16000 + $0) * 0.17) }) }
        try wav.close()
        let m4a = temp("m4a")
        try AudioCapture.encode(wav.url, to: m4a)
        let back = try AudioCapture.decode(m4a, to: temp("wav"))
        #expect(abs(back.seconds - 30) < 0.3)
        let middle = try back.read(200_000..<216_000)
        #expect(abs((middle.reduce(0) { $0 + $1 * $1 } / 16000).squareRoot() - 0.212) < 0.03)
    }

    @Test func libraryKeepsTheMeetingWhenRenamed() {
        let lib = Library.shared, id = MeetingFile.stem(date: lib.freeDate(Date(timeIntervalSince1970: 1_000_000_000)), title: "")
        lib.create(id: id, title: "", content: MeetingFile.build(stem: id, audio: nil, lines: [Line(id: 0, start: 1, text: "Hello", speaker: "Sprecher 1")]))
        #expect(lib[id]?.title == nil)
        lib.saveSummary(Summary(title: "First talk", summary: "We said hello.", todos: [.init(text: "Reply", owner: "Sprecher 1")]), for: id)
        #expect(lib[id]?.title == "First talk")
        lib.renameSpeaker("Sprecher 1", to: "Anna", in: id)
        #expect(lib[id]?.speakers == ["Anna"])
        #expect(lib[id]?.summary.contains("**Anna**") == true)
        lib.delete(id)
        #expect(lib[id] == nil)
    }
}
