import MeetingCore
import SwiftUI

/// The Mac app's look: calm warm greys, soft filled surfaces, one green for "live", serif only for titles.
enum Theme {
    static let accent = dyn(0x17804F, 0x35B57C)
    static let canvas = dyn(0xF4F3F0, 0x1B1A18)
    static let card = dyn(0xFCFCFB, 0x232220)
    static let fill = dyn(0xEAE7E0, 0x302E2B)
    static let beige = dyn(0xE4DFD5, 0x3B3834)
    static let line = dyn(0xE0DCD3, 0x3A3733)
    static let muted = dyn(0x6E6A63, 0xA39E95)
    static let speakers: [Color] = [.orange, .blue, .purple, .green, .pink, .teal, .indigo, .brown]

    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { t in
            let h = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(h >> 16 & 0xFF) / 255, green: CGFloat(h >> 8 & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
        })
    }
}

/// Files keep the Mac app's German wording; the interface shows it in English.
func shownSpeaker(_ s: String) -> String { s.hasPrefix("Sprecher ") ? "Speaker " + s.dropFirst(9) : s }

func clock(_ seconds: Double) -> String {
    Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
}

func clockSeconds(_ stamp: String) -> Double? {
    let p = stamp.split(separator: ":").compactMap { Double($0) }
    return p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : nil
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(Theme.muted).accessibilityAddTraits(.isHeader)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.95 : 1).opacity(c.isPressed ? 0.8 : 1)
            .animation(c.isPressed ? .easeOut(duration: 0.08) : .spring(response: 0.3, dampingFraction: 0.55), value: c.isPressed)
    }
}

struct RecordDot: View {
    var body: some View { Circle().strokeBorder(lineWidth: 2.5).frame(width: 20, height: 20).overlay(Circle().frame(width: 9, height: 9)).accessibilityHidden(true) }
}

struct Waveform: View {
    let levels: [Float]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule().fill(Theme.accent.opacity(0.35 + 0.65 * Double(levels[i]))).frame(height: max(3, CGFloat(levels[i]) * 36))
            }
        }
        .frame(height: 36).animation(.easeOut(duration: 0.12), value: levels).accessibilityHidden(true)
    }
}

struct Avatar: View {
    let name: String, color: Color
    var body: some View {
        Text(name.hasPrefix("Sprecher ") ? String(name.dropFirst(9)) : name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
            .font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(color)
            .frame(width: 26, height: 26).background(color.opacity(0.16), in: Circle()).accessibilityHidden(true)
    }
}

/// The small part of Markdown that summaries and answers use. Tapping a time stamp plays from there.
struct MarkdownText: View {
    let text: String
    var play: ((Double) -> Void)?
    var toggle: ((String) -> Void)?

    private static let headings = ["Entscheidungen": "Decisions", "Offene Punkte": "Open questions", "Ideen": "Ideas", "Probleme": "Issues"]
    private static let time = #/\s*`(\d\d:\d\d:\d\d)`\s*$/#

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in row(line) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ line: String) -> some View {
        if line.trimmingCharacters(in: .whitespaces).isEmpty {
            EmptyView()
        } else if line.hasPrefix("#") {
            let h = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
            SectionLabel(Self.headings[h] ?? h).padding(.top, 10)
        } else if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") {
            let done = line.hasPrefix("- [x] ")
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button { toggle?(line) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? Theme.accent : Theme.muted)
                        inline(String(line.dropFirst(6)).replacing(" · bis ", with: " · by ")).strikethrough(done).foregroundStyle(done ? Theme.muted : .primary)
                            .multilineTextAlignment(.leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(toggle == nil)
                .accessibilityValue(done ? "Done" : "Open")
                Spacer(minLength: 0)
                stamp(line)
            }
        } else if line.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(Theme.muted).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                inline(String(line.dropFirst(2)))
                Spacer(minLength: 0)
                stamp(line)
            }
        } else if line.hasPrefix("> ") {
            inline(String(line.dropFirst(2))).italic().padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(Theme.accent).frame(width: 3) }
        } else { inline(line) }
    }

    private func inline(_ s: String) -> Text {
        let s = s.replacing(Self.time, with: "").replacing(#/\bSprecher (\d+)/#) { "Speaker \($0.1)" }
        return Text((try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s))
    }

    @ViewBuilder private func stamp(_ line: String) -> some View {
        if let m = line.firstMatch(of: Self.time), let play, let t = clockSeconds(String(m.1)) {
            Button(clock(t)) { play(t) }.font(.caption.monospacedDigit()).foregroundStyle(Theme.muted).buttonStyle(.plain)
                .accessibilityLabel("Play from \(clock(t))")
        }
    }
}

extension View {
    func card() -> some View { padding(16).background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous)) }
    func chip(_ selected: Bool = false) -> some View {
        font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 36)
            .background(selected ? Theme.beige : Theme.card, in: Capsule()).overlay(Capsule().strokeBorder(Theme.line)).contentShape(Capsule())
    }
}
