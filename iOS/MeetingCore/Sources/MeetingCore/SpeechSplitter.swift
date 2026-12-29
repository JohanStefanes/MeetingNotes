/// Cuts a recording into utterances at pauses, from the voice probability of each audio chunk.
/// Same timing rules as Silero's own iterator, which the Mac app uses: 0.5 s of silence ends an utterance, 25 s at most.
public struct SpeechSplitter: Sendable {
    public static let rate = 16000
    static let threshold: Float = 0.5, release: Float = 0.35
    static let minSilence = rate / 2, maxSpeech = 25 * rate, minSpeech = rate / 4
    // the detector reacts late: without this padding short first words ("Ja", "Not") get clipped
    static let padBefore = rate * 2 / 5, padAfter = rate / 5

    public private(set) var speechStart: Int?   // padded start of the utterance being spoken
    private var rawStart = 0, position = 0, lastEnd = 0
    private var silenceFrom: Int?

    public init() {}
    public var isSpeaking: Bool { speechStart != nil }

    /// Feeds the probability of the next `count` samples; returns an utterance (sample range) when one just ended.
    public mutating func feed(_ probability: Float, count: Int) -> Range<Int>? {
        let from = position
        position += count
        if probability >= Self.threshold {
            silenceFrom = nil
            if speechStart == nil { begin(at: from) }
        } else if speechStart != nil, probability < Self.release, silenceFrom == nil {
            silenceFrom = from
        }
        guard speechStart != nil else { return nil }
        if let s = silenceFrom, position - s >= Self.minSilence { return end(at: s) }
        if position - rawStart >= Self.maxSpeech {   // someone talks without a pause: cut here and go on
            let r = end(at: position, padAfter: 0)
            begin(at: position, padBefore: 0)
            return r
        }
        return nil
    }

    /// End of the recording: whatever is still being spoken.
    public mutating func finish() -> Range<Int>? { speechStart == nil ? nil : end(at: silenceFrom ?? position) }

    private mutating func begin(at s: Int, padBefore: Int = padBefore) {
        rawStart = s; silenceFrom = nil
        speechStart = max(lastEnd, s - padBefore)
    }

    private mutating func end(at e: Int, padAfter: Int = padAfter) -> Range<Int>? {
        let start = speechStart!, stop = min(position, e + padAfter)
        speechStart = nil; silenceFrom = nil
        guard e - rawStart >= Self.minSpeech, stop - start >= Self.rate / 2 else { return nil }
        lastEnd = stop
        return start..<stop
    }
}
