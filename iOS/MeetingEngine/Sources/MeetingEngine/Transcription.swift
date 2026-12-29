import CoreML
import FluidAudio
import Foundation
import MeetingCore

/// The models needed while a meeting runs.
public struct SpeechModels: Sendable {
    let large: Whisper, tiny: Whisper, vad: VadManager

    public static func isDownloaded(in folder: URL) -> Bool {
        Whisper.isDownloaded(Whisper.large, in: folder) && Whisper.isDownloaded(Whisper.tiny, in: folder)
    }

    /// `largeModel` is only for tests on slow machines.
    public static func load(in folder: URL, largeModel: String = Whisper.large,
                            progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> SpeechModels {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let vad = try await VadManager(config: VadConfig(defaultThreshold: 0.5, computeUnits: .cpuOnly))   // tiny model: the CPU is enough
        let tiny = try await Whisper(Whisper.tiny, in: folder)
        return SpeechModels(large: try await Whisper(largeModel, in: folder, progress: progress), tiny: tiny, vad: vad)
    }
}

/// Transcribes a WAV file, also one that is still being recorded: it reads from disk whatever has arrived. So the
/// recording never waits for the models, and a crashed or imported meeting takes exactly the same path as a live one.
public actor Transcription {
    public enum Event: Sendable {
        case speaking(Bool)
        case partial(String)                      // sentence still being spoken, revised about once a second
        case segments([Segment], upTo: Double)    // final text, and the point in time up to which all is done
    }
    private struct Utterance { let range: Range<Int>, language: String }
    private static let rate = WavFile.rate

    private let models: SpeechModels, wav: WavFile, mainLanguage: String, vocab: String
    private let emit: @Sendable (Event) -> Void
    private var waiting: [Utterance] = []
    private var speechStart: Int?
    private var language: String
    private var listened = false   // the whole file went through voice detection

    /// mainLanguage: "de", "en" or "pt" (Portuguese is only ever recognised when chosen).
    public init(models: SpeechModels, wav: WavFile, mainLanguage: String, vocab: String, emit: @escaping @Sendable (Event) -> Void) {
        (self.models, self.wav, self.mainLanguage, self.vocab, self.emit) = (models, wav, mainLanguage, vocab, emit)
        language = mainLanguage
    }

    /// Runs until `isRecording` is false and everything is transcribed. `from`: seconds already done earlier.
    public func run(from: Double = 0, isRecording: @escaping @Sendable () -> Bool, wantsPartials: @escaping @Sendable () -> Bool) async throws {
        async let listening: Void = listen(from: Int(from * Double(Self.rate)), isRecording)
        do { try await write(wantsPartials) } catch { listened = true; throw error }
        try await listening
    }

    // MARK: voice detection

    private func listen(from start: Int, _ isRecording: @Sendable () -> Bool) async throws {
        defer { listened = true }
        var splitter = SpeechSplitter(), state = VadState.initial(), pos = start
        while true {
            try Task.checkCancellation()
            let recording = isRecording()   // before count: audio written after this check is seen next round
            let end = wav.count
            guard end - pos >= VadManager.chunkSize || (!recording && end > pos) else {
                if !recording { break }
                try await Task.sleep(for: .milliseconds(80))
                continue
            }
            if waiting.count > 40 { try await Task.sleep(for: .milliseconds(200)); continue }   // imported file: don't run far ahead
            let chunk = try wav.read(pos..<min(end, pos + VadManager.chunkSize))
            let padded = chunk + [Float](repeating: 0, count: VadManager.chunkSize - chunk.count)
            let result = try await models.vad.processStreamingChunk(padded, state: VadStreamState(modelState: state))
            state = result.state.modelState
            pos += chunk.count
            let was = splitter.isSpeaking
            let done = splitter.feed(result.probability, count: chunk.count)
            speechStart = splitter.speechStart.map { $0 + start }
            if splitter.isSpeaking != was { emit(.speaking(!was)) }
            if let done { try await enqueue(done.lowerBound + start..<done.upperBound + start) }
        }
        speechStart = nil
        if let last = splitter.finish() { try await enqueue(last.lowerBound + start..<last.upperBound + start) }
        emit(.speaking(false))
    }

    private func enqueue(_ range: Range<Int>) async throws {
        let detected = await models.tiny.language(of: try wav.read(range))
        language = WhisperText.liveLanguage(detected, main: mainLanguage)
        waiting.append(Utterance(range: range, language: language))
    }

    // MARK: text

    private func write(_ wantsPartials: @Sendable () -> Bool) async throws {
        var lastPartial = ContinuousClock.now
        while true {
            try Task.checkCancellation()
            if !waiting.isEmpty {
                try await transcribeNext()
            } else if listened {
                return
            } else if let start = speechStart, wantsPartials(), lastPartial.duration(to: .now) > .milliseconds(700),
                      wav.count - start > Self.rate * 7 / 10 {   // shorter: whisper invents words
                let audio = try wav.read(max(start, wav.count - 28 * Self.rate)..<wav.count)
                let text = try? await models.large.transcribe(audio, language: language, vocab: vocab, draft: true)
                    .segments.map(\.text).joined(separator: " ")
                if let text, !text.isEmpty, speechStart == start { emit(.partial(text)) }   // still the same sentence
                lastPartial = .now
            } else {
                try await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    /// Everything waiting in one language goes into one request (one 30 s pass), which is how it catches up.
    private func transcribeNext() async throws {
        let n = WhisperText.pack(waiting.map { ($0.language, Double($0.range.count) / Double(Self.rate)) })
        let batch = Array(waiting.prefix(n))
        let (audio, spans) = WhisperText.join(try batch.map { try wav.read($0.range) }, rate: Self.rate)
        let lang = batch[0].language
        var (segments, score) = try await models.large.transcribe(audio, language: lang, vocab: vocab)
        if WhisperText.isDoubtful(lang, score: score),   // Swiss German heard as another language
           let german = try? await models.large.transcribe(audio, language: "de", vocab: vocab), german.score > score {
            segments = german.segments
        }
        waiting.removeFirst(n)   // only now: a failed request can be resumed from the last finished one
        let parts = WhisperText.split(segments, spans: spans)
        let absolute = zip(batch, parts).flatMap { u, part in
            let zero = Double(u.range.lowerBound) / Double(Self.rate)
            return part.map { Segment(zero + $0.start, zero + $0.end, $0.text) }
        }
        emit(.segments(absolute, upTo: Double(batch.last!.range.upperBound) / Double(Self.rate)))
    }
}
