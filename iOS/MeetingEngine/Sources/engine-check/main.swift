// Runs a recording through the iPhone app's engine and prints the meeting file:
//   swift run -c release engine-check audio.wav [--model openai_whisper-base] [--people N] [--vocab "A, B"] [--language de]
import Foundation
import MeetingCore
import MeetingEngine

let args = CommandLine.arguments
func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

final class Box: @unchecked Sendable { var segments: [Segment] = [] }   // only touched from the engine's actor, read after it ended

let models = try await SpeechModels.load(in: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/meeting-engine"),
                                         largeModel: value("--model") ?? Whisper.large)
let input = URL(fileURLWithPath: args[1])
let work = FileManager.default.temporaryDirectory.appendingPathComponent("engine-check.wav")   // opening rewrites the header: use a copy
try? FileManager.default.removeItem(at: work)
try FileManager.default.copyItem(at: input, to: work)
let wav = try WavFile(opening: work), box = Box(), clock = ContinuousClock(), start = clock.now
log("audio: \(wav.seconds) s")
let run = Transcription(models: models, wav: wav, mainLanguage: value("--language") ?? "de", vocab: value("--vocab") ?? "") {
    if case .segments(let s, _) = $0 { box.segments += s }
}
try await run.run(isRecording: { false }, wantsPartials: { false })
log("transcribed in \(clock.now - start)")
let people = value("--people").flatMap(Int.init)
let turns = try await Voices.turns(work, people: people)
log("voices: \(Set(turns.map(\.speaker)).count), total \(clock.now - start)")
let lines = Speakers.lines(box.segments, turns: turns, people: people, exact: people != nil, myName: "Ich")
print(MeetingFile.build(stem: "check", audio: nil, lines: lines))
