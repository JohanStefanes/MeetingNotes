import Foundation

/// One stretch of one voice; `voice` is its unit embedding (nil when the stretch was too short for one).
public struct Turn: Equatable, Codable, Sendable {
    public var start: Double, end: Double, speaker: String, voice: [Float]?
    public init(_ start: Double, _ end: Double, _ speaker: String, voice: [Float]? = nil) {
        (self.start, self.end, self.speaker, self.voice) = (start, end, speaker, voice)
    }
    var length: Double { end - start }
}

/// Who said what. Port of Resources/diarize.py for one microphone; thresholds were measured there for the same
/// voice model (FluidAudio's WeSpeaker vectors).
public enum Speakers {
    public static let me = "\u{0}me"
    static let minSpeech = 20.0, minShare = 0.03         // less speech than this is a fragment, not a person
    static let mergeSimilarity: Float = 0.85             // averaged voices this alike are one person
    static let meSimilarity: Float = 0.7                 // a speaker this close to your voice sample is you …
    static let meTurn: Float = 0.65                      // … and so is a single stretch ≥ 1.5 s
    static let paragraph = 160, lineSpan = 15.0, sentenceMax = 20.0

    /// Segments + voice turns → meeting lines with names ("Sprecher 1", …, your own name).
    public static func lines(_ segments: [Segment], turns: [Turn], people: Int? = nil, exact: Bool = false,
                             myVoice: [Float]? = nil, myName: String) -> [Line] {
        let clean = exact ? turns : absorb(turns, maxSpeakers: people)
        return render(assign(sentences(segments), clean == [] ? [] : markMe(clean, voice: myVoice)), myName: myName)
    }

    /// Joins pieces of an unfinished sentence, so a speaker change can't cut it in two.
    public static func sentences(_ segments: [Segment]) -> [Segment] {
        var out: [Segment] = []
        for s in segments {
            if let last = out.last, !last.text.endsSentence, s.start - last.end < 1, s.end - last.start <= sentenceMax {
                out[out.count - 1] = Segment(last.start, s.end, "\(last.text) \(s.text)")
            } else { out.append(s) }
        }
        return out
    }

    /// Each segment goes to the turn it overlaps most; with no overlap, to the nearest one.
    static func assign(_ segments: [Segment], _ turns: [Turn]) -> [(start: Double, speaker: String?, text: String)] {
        segments.map { s in
            func overlap(_ t: Turn) -> Double { min(s.end, t.end) - max(s.start, t.start) }
            let mid = (s.start + s.end) / 2
            let best = turns.max { overlap($0) < overlap($1) }
            let spk = best.map { overlap($0) > 0 ? $0.speaker : nearest(mid, turns)!.speaker }
            return (s.start, spk, s.text)
        }
    }

    private static func nearest(_ mid: Double, _ turns: [Turn]) -> Turn? {
        turns.min { min(abs(mid - $0.start), abs(mid - $0.end)) < min(abs(mid - $1.start), abs(mid - $1.end)) }
    }

    /// Merges consecutive sentences of one speaker into paragraphs and numbers speakers by first appearance.
    static func render(_ labeled: [(start: Double, speaker: String?, text: String)], myName: String) -> [Line] {
        let many = Set(labeled.compactMap(\.speaker)).count > 1
        var names: [String: String] = [:], numbered = 0
        var out: [(start: Double, speaker: String?, texts: [String])] = []
        for (start, spk, text) in labeled {
            if let spk, names[spk] == nil {
                if spk == me { names[spk] = myName } else { numbered += 1; names[spk] = "Sprecher \(numbered)" }
            }
            if let last = out.last, last.speaker == spk {
                let full = last.texts.joined(separator: " ").count > paragraph || start - last.start >= lineSpan
                if !(full && last.texts.last!.endsSentence) { out[out.count - 1].texts.append(text); continue }
            }
            out.append((start, spk, [text]))
        }
        return out.enumerated().map { i, l in
            Line(id: i, start: l.start.rounded(.down), text: l.texts.joined(separator: " "),
                 speaker: many ? l.speaker.flatMap { names[$0] } : nil)
        }
    }

    /// Folds fragment speakers into real ones; with `maxSpeakers` the most alike voices merge until they fit.
    static func absorb(_ turns: [Turn], maxSpeakers: Int? = nil) -> [Turn] {
        var talk: [String: Double] = [:], order: [String] = []
        for t in turns { if talk[t.speaker] == nil { order.append(t.speaker) }; talk[t.speaker, default: 0] += t.length }
        guard !talk.isEmpty else { return turns }
        let ranked = order.enumerated().sorted { (talk[$0.element]!, -$0.offset) > (talk[$1.element]!, -$1.offset) }.map(\.element)
        let total = talk.values.reduce(0, +)
        let floor = max(min(minSpeech, total / 10), minShare * total)   // in a short talk nobody reaches 20 s
        var keep = ranked.filter { talk[$0]! >= floor }
        if keep.isEmpty { keep = [ranked[0]] }

        var voice: [String: [Float]] = [:]
        for s in keep { voice[s] = average(turns, s, count: 20) }

        var alias: [String: String] = [:]   // merged speaker → the longer-talking one it joins
        for (i, s) in keep.enumerated() {
            guard let vs = voice[s] else { continue }
            for t in keep[..<i] where alias[t] == nil {
                if let vt = voice[t], dot(vs, vt) >= mergeSimilarity { alias[s] = t; break }
            }
        }
        keep.removeAll { alias[$0] != nil }
        while let m = maxSpeakers, keep.count > max(m, 1) {
            var best: (sim: Float, into: String, from: String)?
            for (i, s) in keep.enumerated() {
                for t in keep[..<i] {
                    if let a = voice[s], let b = voice[t], dot(a, b) > best?.sim ?? -2 { best = (dot(a, b), t, s) }
                }
            }
            let (into, from) = best.map { ($0.into, $0.from) } ?? (keep[keep.count - 2], keep[keep.count - 1])
            alias[from] = into
            keep.removeAll { $0 == from }
        }
        func resolve(_ s: String) -> String { var s = s; while let a = alias[s] { s = a }; return s }
        let kept = turns.filter { keep.contains(resolve($0.speaker)) }
        return turns.map { t in
            var t = t
            let s = resolve(t.speaker)
            if keep.contains(s) { t.speaker = s; return t }
            if t.length >= 0.5, let v = t.voice, let k = keep.filter({ voice[$0] != nil }).max(by: { dot(voice[$0]!, v) < dot(voice[$1]!, v) }) {
                t.speaker = k
            } else if let n = nearest((t.start + t.end) / 2, kept) { t.speaker = resolve(n.speaker) }
            return t
        }
    }

    /// Relabels your turns: long ones by their own voice, short ones only next to a long turn of yours.
    static func markMe(_ turns: [Turn], voice: [Float]?) -> [Turn] {
        guard let voice else { return turns }
        var mine: String?, best = meSimilarity
        for s in Set(turns.map(\.speaker)) {
            if let v = average(turns, s, count: 10), dot(v, voice) > best { best = dot(v, voice); mine = s }
        }
        let long = turns.map { t in t.length >= 1.5 ? t.voice.map { dot($0, voice) >= meTurn } : nil }   // nil: too short to tell
        return turns.enumerated().map { i, t in
            var t = t
            let near = [i - 1, i + 1].contains { turns.indices.contains($0) && long[$0] == true }
            if long[i] ?? (t.speaker == mine && near) { t.speaker = me }
            return t
        }
    }

    /// Mean voice of a speaker's longest turns, as a unit vector.
    private static func average(_ turns: [Turn], _ speaker: String, count: Int) -> [Float]? {
        mean(turns.filter { $0.speaker == speaker && $0.length >= 1 }.sorted { $0.length > $1.length }.prefix(count).compactMap(\.voice))
    }

    public static func mean(_ vectors: [[Float]]) -> [Float]? {
        guard var sum = vectors.first else { return nil }
        for v in vectors.dropFirst() { for i in sum.indices { sum[i] += v[i] } }
        return unit(sum)
    }

    public static func unit(_ v: [Float]) -> [Float] {
        let n = dot(v, v).squareRoot()
        return n > 0 ? v.map { $0 / n } : v
    }

    static func dot(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
}
