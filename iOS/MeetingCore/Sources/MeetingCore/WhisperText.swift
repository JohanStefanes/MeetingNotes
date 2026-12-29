import Foundation

/// A piece of recognised speech. Times in seconds.
public struct Segment: Equatable, Codable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String
    public init(_ start: Double, _ end: Double, _ text: String) { (self.start, self.end, self.text) = (start, end, text) }
}

/// Cleaning whisper's output and choosing its language. Port of Resources/engine.py; the reasons for each rule and
/// how the thresholds were measured are documented there.
public enum WhisperText {
    public static let packMax = 28.0   // s of speech per request (whisper's window is 30 s)
    static let gap = 0.3               // s of silence between packed utterances

    /// A plain sentence steers spelling (names, jargon) without whisper copying a label into the transcript.
    public static func prompt(_ language: String, vocab: String) -> String {
        let v = String(vocab.trimmed.prefix(600))
        return switch language {
        case "en": "A meeting in English" + (v.isEmpty ? "." : " about \(v).")
        case "pt": "Reunião em português do Brasil, você está ótimo" + (v.isEmpty ? "." : ", sobre \(v).")
        default: "Besprechung auf Deutsch" + (v.isEmpty ? "." : " über \(v).")
        }
    }

    /// Detected language → the one to transcribe in: Portuguese only when it is the chosen main language,
    /// anything unknown is most likely (Swiss) German.
    public static func liveLanguage(_ detected: String, main: String) -> String {
        ["de", "en"].contains(detected) || (detected == "pt" && main == "pt") ? detected : "de"
    }

    /// A result scoring below this is probably Swiss German heard as another language: transcribe again as German.
    public static func isDoubtful(_ language: String, score: Double) -> Bool {
        score < (["en": -1.0, "pt": -0.5][language] ?? -9)
    }

    /// whisper sometimes ends a segment mid-word ("Pilotpro" + "jekt"): a piece without a leading space continues it.
    public static func glue(_ segments: [Segment]) -> [Segment] {
        var out: [Segment] = []
        for s in segments where !s.text.trimmed.isEmpty {
            if let last = out.last, !s.text.hasPrefix(" ") {
                out[out.count - 1] = Segment(last.start, s.end, last.text + s.text.trimmed)
            } else {
                out.append(Segment(s.start, s.end, s.text.trimmed))
            }
        }
        return out
    }

    private static let phantom = Pattern(#"wir sehen uns im (nächsten )?video|untertitel (im auftrag|von|der amara)|danke fürs zuschauen|vielen dank fürs zuschauen|abonnier|thanks? (you )?for watching|subscribe to"#, .caseInsensitive)
    private static let noise = Pattern(#"\b(Begriff(e|en)?|Terms?|Termos?):\s*|\*[^*]{1,30}\*\s*"#)
    private static let stockEnglish = Pattern(#"^(thank you( very much| so much)?|thanks|see you( later)?|bye( bye)?|you)[.!]?$"#, .caseInsensitive)

    /// Drops invented subtitle sentences, sound notes, decoding loops and (outside English) lone English stock phrases.
    public static func scrub(_ segments: [Segment], language: String = "de") -> [Segment] {
        segments.compactMap { s in
            let keep = unloop(noise.replace(s.text, with: "").trimmed).sentences.filter {
                !$0.isEmpty && !phantom.matches($0) && !(language != "en" && stockEnglish.matches($0))
            }
            return keep.isEmpty ? nil : Segment(s.start, s.end, keep.joined(separator: " "))
        }
    }

    /// A phrase of 2–6 words 3+ times in a row keeps one copy; a sentence of 4+ words twice in a row keeps one.
    /// Single words are left alone: "Ja. Ja. Ja." is how people talk.
    public static func unloop(_ text: String) -> String {
        let toks = Pattern(#"\S+\s*"#).all(text).compactMap { $0[0] }
        let key = toks.map { $0.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" } }
        var out: [String] = [], i = 0
        scan: while i < toks.count {
            for n in 2...6 where i + n <= toks.count {
                let phrase = key[i..<i + n]
                guard phrase.allSatisfy({ !$0.isEmpty }) else { continue }
                var reps = 1
                while i + (reps + 1) * n <= toks.count, key[(i + reps * n)..<(i + (reps + 1) * n)].elementsEqual(phrase) { reps += 1 }
                if reps >= 3 {
                    out += toks[(i + (reps - 1) * n)..<(i + reps * n)]   // the last copy keeps its own end punctuation
                    i += reps * n
                    continue scan
                }
            }
            out.append(toks[i]); i += 1
        }
        var kept: [String] = [], last = ""
        for s in out.joined().trimmed.sentences {
            let norm = Pattern(#"\W+"#).replace(s, with: " ").trimmed.lowercased()
            if norm == last, norm.split(separator: " ").count >= 4 { continue }
            kept.append(s); last = norm
        }
        return kept.joined(separator: " ")
    }

    /// How many of the waiting utterances (language, seconds) fit one request: same language, at least one.
    public static func pack(_ items: [(language: String, seconds: Double)]) -> Int {
        var n = 0, total = 0.0
        for it in items {
            if n > 0, it.language != items[0].language || total + it.seconds + gap > packMax { break }
            n += 1; total += it.seconds + gap
        }
        return n
    }

    /// Audio of several utterances in one request, with the span each one takes in it.
    public static func join(_ parts: [[Float]], rate: Int) -> (samples: [Float], spans: [ClosedRange<Double>]) {
        var samples: [Float] = [], spans: [ClosedRange<Double>] = []
        for p in parts {
            let start = Double(samples.count) / Double(rate)
            samples += p
            spans.append(start...(Double(samples.count) / Double(rate)))
            samples += [Float](repeating: 0, count: Int(Double(rate) * gap))
        }
        return (samples, spans)
    }

    /// Gives each packed utterance the segments whose midpoint falls in its span, with times relative to its start.
    public static func split(_ segments: [Segment], spans: [ClosedRange<Double>]) -> [[Segment]] {
        var out = [[Segment]](repeating: [], count: spans.count)
        for s in segments {
            let mid = (s.start + s.end) / 2
            func distance(_ r: ClosedRange<Double>) -> Double {
                r.contains(mid) ? 0 : min(abs(mid - r.lowerBound), abs(mid - r.upperBound))
            }
            guard let k = spans.indices.min(by: { distance(spans[$0]) < distance(spans[$1]) }) else { continue }
            let zero = spans[k].lowerBound
            out[k].append(Segment(max(0, s.start - zero), max(0, s.end - zero), s.text))
        }
        return out
    }
}
