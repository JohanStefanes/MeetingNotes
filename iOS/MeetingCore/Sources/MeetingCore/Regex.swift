import Foundation

/// Small wrapper: compiled once, returns whole match and groups as strings.
struct Pattern: @unchecked Sendable {   // NSRegularExpression is immutable and thread-safe
    let re: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        re = try! NSRegularExpression(pattern: pattern, options: options)
    }

    func matches(_ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    func groups(_ s: String) -> [String?]? {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).map { groups($0, s) }
    }

    func all(_ s: String) -> [[String?]] {
        re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { groups($0, s) }
    }

    func replace(_ s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    private func groups(_ m: NSTextCheckingResult, _ s: String) -> [String?] {
        (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// "A. B? C" → ["A.", "B?", "C"]
    var sentences: [String] {
        Pattern(#"(?<=[.!?])\s+"#).replace(self, with: "\u{1}").components(separatedBy: "\u{1}")
    }

    var endsSentence: Bool { hasSuffix(".") || hasSuffix("!") || hasSuffix("?") }
}
