import MeetingCore
import SwiftUI

/// Questions about a running or finished meeting.
struct AskView: View {
    let id: String, title: String, lines: [Line], notes: String, recipes: [Recipe]
    @State private var question = ""
    @State private var settings = false
    private let assistant = Assistant.shared

    var body: some View {
        VStack(spacing: 12) {
            if !assistant.hasKey {
                ContentUnavailableView {
                    Label("Connect Claude", systemImage: "sparkles")
                } description: { Text("Questions and summaries use your own Claude API key. The meeting text is sent to Claude only when you ask.") } actions: {
                    Button("Add API key") { settings = true }.buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array((recipes + Prefs.buttons).enumerated()), id: \.offset) { _, r in Button(r.label) { ask(r) }.buttonStyle(.plain).chip() }
                    }
                    .padding(.horizontal, 20)
                }
                .disabled(lines.isEmpty)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach((assistant.answers[id] ?? []).reversed()) { a in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(a.question).font(.headline)
                                if !a.done { ProgressView() }
                                else if a.failed { Text(a.text).foregroundStyle(.orange) }
                                else {
                                    MarkdownText(text: a.text).textSelection(.enabled)
                                    HStack(spacing: 20) {
                                        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = a.text }
                                        ShareLink(item: a.text)
                                    }
                                    .labelStyle(.iconOnly).foregroundStyle(Theme.muted)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).card()
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 20)
                }
                HStack {
                    TextField("Ask about this meeting", text: $question, axis: .vertical).lineLimit(1...4).onSubmit(send)
                    Button("Send", systemImage: "arrow.up.circle.fill", action: send).labelStyle(.iconOnly).font(.title2)
                        .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || lines.isEmpty)
                }
                .padding(.horizontal, 16).padding(.vertical, 10).background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 20).padding(.bottom, 8)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $settings) { SettingsView() }
    }

    private func send() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        question = ""; ask(.ask, q)
    }

    private func ask(_ r: Recipe, _ extra: String = "") {
        Task { await assistant.ask(r, about: id, title: title, lines: lines, notes: notes, extra: extra) }
    }
}
