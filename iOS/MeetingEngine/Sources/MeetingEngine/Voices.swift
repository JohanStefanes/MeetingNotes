import CoreML
import FluidAudio
import Foundation
import MeetingCore

/// Speaker recognition after the meeting: the Mac app's FluidAudio pipeline, kept off the GPU like whisper.
public enum Voices {
    public static func prepare() async throws { _ = try await manager(.default) }

    /// Voice turns of a recording. people: how many were there (nil = unknown).
    public static func turns(_ wav: URL, people: Int? = nil) async throws -> [Turn] {
        let m = try await manager(people.map { OfflineDiarizerConfig.default.withSpeakers(exactly: $0) } ?? .default)
        let (source, _) = try AudioSourceFactory().makeDiskBackedSource(from: wav, targetSampleRate: WavFile.rate)
        defer { source.cleanup() }
        let segments = try await m.process(audioSource: source, audioLoadingSeconds: 0).segments
        guard !segments.isEmpty else { return [] }
        let vectors = try await m.embedSpans(audioSource: source, spans: segments.map { Double($0.startTimeSeconds)..<Double($0.endTimeSeconds) })
        return zip(segments, vectors).map { s, v in
            Turn(Double(s.startTimeSeconds), Double(s.endTimeSeconds), s.speakerId, voice: v.isEmpty ? nil : Speakers.unit(v))
        }
    }

    /// Fingerprint of one voice from a ~20 s sample: the mean of 3 s windows, so pauses and one odd word don't dominate.
    public static func enroll(_ wav: WavFile) async throws -> [Float]? {
        let rate = Double(WavFile.rate), seconds = wav.seconds
        let windows = try stride(from: 0, to: max(seconds - 1, 0.1), by: 1.5).map { $0..<min($0 + 3, seconds) }.filter { w in
            let a = try wav.read(Int(w.lowerBound * rate)..<Int(w.upperBound * rate))
            return (a.reduce(0) { $0 + $1 * $1 } / Float(max(a.count, 1))).squareRoot() >= 0.004   // skip silence
        }
        guard windows.count >= 3 else { return nil }
        let source = ArrayAudioSampleSource(samples: try wav.read(0..<wav.count))
        return Speakers.mean(try await manager(.default).embedSpans(audioSource: source, spans: windows).filter { !$0.isEmpty }.map(Speakers.unit))
    }

    private static func manager(_ config: OfflineDiarizerConfig) async throws -> OfflineDiarizerManager {
        let m = OfflineDiarizerManager(config: config), c = MLModelConfiguration()
        c.computeUnits = .cpuAndNeuralEngine
        try await m.prepareModels(configuration: c)
        return m
    }
}
