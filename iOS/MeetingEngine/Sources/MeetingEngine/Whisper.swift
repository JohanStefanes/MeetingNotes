import CoreML
import Foundation
import MeetingCore
import WhisperKit

/// whisper on the Neural Engine. Everything avoids the GPU: iOS forbids GPU work while the app is in the background,
/// which is where it is during most of a meeting.
public actor Whisper {
    public static let large = "openai_whisper-large-v3-v20240930_626MB"   // large-v3-turbo, the Mac app's model, compressed
    public static let tiny = "openai_whisper-tiny"
    private let kit: WhisperKit

    /// Loads a model; downloads it first when it is missing. progress: 0…1 of the download.
    public init(_ model: String, in folder: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let marker = folder.appendingPathComponent("\(model).path")   // written after a complete download
        var path = (try? String(contentsOf: marker, encoding: .utf8)).map { folder.appendingPathComponent($0) }
        let firstTime = path == nil
        if path == nil {
            let url = try await WhisperKit.download(variant: model, downloadBase: folder) { progress($0.fractionCompleted) }
            // relative: iOS moves the app's container between updates
            try url.path.replacingOccurrences(of: folder.path + "/", with: "").write(to: marker, atomically: true, encoding: .utf8)
            path = url
        }
        let ane = ModelComputeOptions(melCompute: .cpuOnly, audioEncoderCompute: .cpuAndNeuralEngine, textDecoderCompute: .cpuAndNeuralEngine)
        do {
            kit = try await WhisperKit(WhisperKitConfig(
                modelFolder: path!.path, tokenizerFolder: folder, computeOptions: ane, verbose: false, logLevel: .error,
                prewarm: firstTime, load: true, download: false))
        } catch {
            try? FileManager.default.removeItem(at: marker)   // damaged or evicted files: download again next time
            throw error
        }
    }

    public static func isDownloaded(_ model: String, in folder: URL) -> Bool {
        guard let p = try? String(contentsOf: folder.appendingPathComponent("\(model).path"), encoding: .utf8) else { return false }
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent(p).path)
    }

    func language(of samples: [Float]) async -> String {
        (try? await kit.detectLangauge(audioArray: Array(samples.prefix(8 * WavFile.rate))).language) ?? "de"
    }

    /// Segments relative to the samples, and the mean log probability.
    func transcribe(_ samples: [Float], language: String, vocab: String, draft: Bool = false) async throws -> (segments: [Segment], score: Double) {
        let prompt = kit.tokenizer.map { t in
            t.encode(text: " " + WhisperText.prompt(language, vocab: vocab)).filter { $0 < t.specialTokens.specialTokenBegin }
        }
        var raw = try await run(samples, language, prompt, draft)
        if raw.isEmpty, !draft { raw = try await run(samples, language, nil, draft) }   // a prompt can make whisper stop at once
        let score = raw.isEmpty ? 0 : raw.reduce(0) { $0 + Double($1.avgLogprob) } / Double(raw.count)
        // glue() relies on the leading space of a new word
        let stripped = raw.first.map { !$0.text.hasPrefix(" ") } ?? false
        let segments = raw.map { Segment(Double($0.start), Double($0.end), stripped ? " " + $0.text : $0.text) }
        return (WhisperText.scrub(WhisperText.glue(segments), language: language), score)
    }

    private func run(_ samples: [Float], _ language: String, _ prompt: [Int]?, _ draft: Bool) async throws -> [TranscriptionSegment] {
        try await kit.transcribe(audioArray: samples, decodeOptions: DecodingOptions(
            task: .transcribe, language: language, temperature: 0, temperatureFallbackCount: draft ? 0 : 2,
            usePrefillPrompt: true, detectLanguage: false, skipSpecialTokens: true, promptTokens: prompt
        )).flatMap(\.segments)
    }
}
