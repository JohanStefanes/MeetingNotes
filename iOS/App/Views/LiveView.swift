import MeetingCore
import SwiftUI

/// The running meeting.
struct LiveView: View {
    private let session = Session.shared
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.transcript
    @State private var camera = false
    enum Tab: String, CaseIterable { case transcript = "Transcript", notes = "Notes", ask = "Ask" }

    var body: some View {
        @Bindable var session = session
        NavigationStack {
            VStack(spacing: 14) {
                TextField("Untitled meeting", text: $session.title).font(.system(.title, design: .serif)).submitLabel(.done).padding(.horizontal, 20)
                HStack(spacing: 14) {
                    Elapsed().font(.title3.weight(.medium)).frame(minWidth: 64, alignment: .leading)
                    Waveform(levels: session.levels)
                }
                .padding(.horizontal, 20)
                if session.interrupted { banner("The microphone is in use by a call or another app. Recording continues when it is free.") }
                modelBanner
                Picker("View", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).padding(.horizontal, 20)
                switch tab {
                case .transcript: transcript
                case .notes:
                    TextEditor(text: $session.notes).scrollContentBackground(.hidden).padding(.horizontal, 16)
                        .overlay(alignment: .topLeading) {
                            if session.notes.isEmpty { Text("Your notes. They also guide the summary.").foregroundStyle(Theme.muted).padding(.horizontal, 21).padding(.top, 8).allowsHitTesting(false) }
                        }
                case .ask: AskView(id: session.job?.id ?? "", title: session.title, lines: session.lines, notes: session.notes, recipes: Recipe.live)
                }
            }
            .background(Theme.canvas)
            .safeAreaInset(edge: .bottom) { controls }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Minimise", systemImage: "chevron.down") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Take photo", systemImage: "camera") { camera = true } }
                    PeopleMenu(people: $session.people)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(Theme.accent)
        .fullScreenCover(isPresented: $camera) { Camera { session.addPhoto($0) }.ignoresSafeArea() }
        .modifier(ErrorAlert(active: true))
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(session.lines) { l in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(clock(l.start)).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                        Text(l.text)
                    }
                }
                if !session.partial.isEmpty { Text(session.partial).foregroundStyle(Theme.muted) }
                else if session.speaking { Image(systemName: "ellipsis").symbolEffect(.variableColor.iterative).foregroundStyle(Theme.muted).accessibilityLabel("Someone is speaking") }
                else if session.lines.isEmpty { Text("Listening. The text appears here while you talk; you can lock the iPhone.").foregroundStyle(Theme.muted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 20)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)   // follows the text unless you scrolled up
    }

    @ViewBuilder private var modelBanner: some View {
        switch ModelStore.shared.state {
        case .downloading(let p): banner("Recording. The text follows once the speech models are downloaded (\(p.formatted(.percent.precision(.fractionLength(0))))).")
        case .preparing: banner("Recording. Speech recognition is getting ready.")
        case .failed(let m): banner("Recording without live text: \(m) It is transcribed later.")
        default: EmptyView()
        }
    }

    private func banner(_ text: String) -> some View {
        Text(text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.horizontal, 20)
    }

    @ViewBuilder private var controls: some View {
        if let stopAt = session.stopAt {
            Button { session.cancelStop() } label: {
                TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                    Text("Keep recording · \(Int(max(0, stopAt.timeIntervalSince(ctx.date)).rounded(.up)))").font(.headline).monospacedDigit()
                }
                .padding(.horizontal, 30).frame(height: 56).glassEffect(.regular.tint(Theme.beige).interactive(), in: .capsule)
            }
            .buttonStyle(.plain).padding(.bottom, 6)
        } else {
            HStack(spacing: 14) {
                Button { session.togglePause() } label: {
                    Image(systemName: session.state == .paused ? "play.fill" : "pause.fill").font(.title3).frame(width: 56, height: 56)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .accessibilityLabel(session.state == .paused ? "Resume" : "Pause")
                Button { session.requestStop() } label: {
                    HStack(spacing: 10) { RoundedRectangle(cornerRadius: 4).fill(Theme.accent).frame(width: 16, height: 16); Text("Stop").font(.headline) }
                        .padding(.horizontal, 34).frame(height: 56).glassEffect(.regular.tint(Theme.beige).interactive(), in: .capsule)
                }
            }
            .buttonStyle(.plain).padding(.bottom, 6)
        }
    }
}

struct PeopleMenu: View {
    @Binding var people: Int?
    var body: some View {
        Menu {
            Picker("People", selection: $people) {
                Text("Detect automatically").tag(Int?.none)
                ForEach(1..<9) { n in Text(n == 1 ? "1 person" : "\(n) people").tag(Int?.some(n)) }
            }
        } label: { Label(people.map { "\($0) people" } ?? "People", systemImage: people == nil ? "person.2" : "person.2.fill") }
    }
}

struct Camera: UIViewControllerRepresentable {
    let done: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera; c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: Camera
        init(_ p: Camera) { parent = p }
        func imagePickerController(_ c: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                let scale = min(1, 2000 / max(image.size.width, image.size.height)), size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let format = UIGraphicsImageRendererFormat(); format.scale = 1
                parent.done(UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.75) { _ in image.draw(in: CGRect(origin: .zero, size: size)) })
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ c: UIImagePickerController) { parent.dismiss() }
    }
}
