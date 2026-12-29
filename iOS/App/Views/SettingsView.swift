import AVFoundation
import MeetingCore
import MeetingEngine
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("meName") private var meName = ""
    @AppStorage("language") private var language = "de"
    @AppStorage("output") private var output = OutputLanguage.meeting
    @AppStorage("claudeModel") private var model = ""
    @AppStorage("autoSummary") private var autoSummary = false
    @AppStorage("calendar") private var calendar = false
    @AppStorage("icloud") private var icloud = true
    @AppStorage("customButtons") private var buttons = ""
    @State private var key = ""
    @State private var dictionary = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Your name", text: $meName).textContentType(.givenName)
                    NavigationLink("Your voice") { VoiceSample() }.badge(Prefs.voice == nil ? "Not set" : "Saved")
                } header: { Text("You") } footer: { Text("With a voice sample, your own words appear under your name.") }
                Section {
                    LanguagePicker(language: $language)
                    NavigationLink("Names and special words") { DictionaryEditor(text: $dictionary) }
                } header: { Text("Speech recognition") } footer: { Text("Runs entirely on this iPhone. Languages can mix within a meeting.") }
                Section {
                    SecureField("Claude API key", text: $key).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onChange(of: key) { Assistant.shared.setKey(key) }
                    Picker("Language", selection: $output) {
                        Text("Same as meeting").tag(OutputLanguage.meeting); Text("English").tag(OutputLanguage.en)
                        Text("German").tag(OutputLanguage.de); Text("Portuguese").tag(OutputLanguage.pt)
                    }
                    Toggle("Summarise every meeting", isOn: $autoSummary)
                    LabeledContent("Model") { TextField(Claude.defaultModel, text: $model).multilineTextAlignment(.trailing).autocorrectionDisabled().textInputAutocapitalization(.never) }
                    NavigationLink("Your own buttons") { ButtonsEditor(text: $buttons) }
                } header: { Text("Summaries and questions") } footer: {
                    Text("Only the text is sent to Claude, never the audio. [Create a key](https://platform.claude.com/settings/keys)")
                }
                Section {
                    Toggle("Sync with the Mac", isOn: $icloud).onChange(of: icloud) { CloudSync.shared.soon() }
                } footer: { Text(icloud ? "\(CloudSync.shared.status)\nText, notes and photos sync through iCloud Drive. Audio stays on this iPhone." : "") }
                Section {
                    Toggle("Use my calendar", isOn: $calendar).onChange(of: calendar) { _, on in
                        Task {
                            if on, !(await CalendarContext.shared.allow()) { calendar = false }
                            CalendarContext.shared.scheduleReminders()
                        }
                    }
                } footer: { Text("Names recordings after the event, suggests its people as speakers and reminds you when it starts.") }
                Section { NavigationLink("Licences") { Licences() } }
            }
            .scrollContentBackground(.hidden).background(Theme.canvas)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Theme.accent)
        .onAppear { key = Keychain.claudeKey; dictionary = Library.shared.dictionary }
    }
}

struct LanguagePicker: View {
    @Binding var language: String
    var body: some View {
        Picker("Main language", selection: $language) { Text("German (also Swiss)").tag("de"); Text("English").tag("en"); Text("Portuguese").tag("pt") }
    }
}

private struct DictionaryEditor: View {
    @Binding var text: String
    var body: some View {
        TextEditor(text: $text).autocorrectionDisabled().padding(.horizontal, 12)
            .safeAreaInset(edge: .top) { Text("One name or term per line. Recognition spells them this way. Shared with your Mac.").font(.footnote).foregroundStyle(Theme.muted).padding(12) }
            .navigationTitle("Names and words").navigationBarTitleDisplayMode(.inline)
            .onDisappear { if text != Library.shared.dictionary { Library.shared.dictionary = text } }
    }
}

private struct ButtonsEditor: View {
    @Binding var text: String
    var body: some View {
        TextEditor(text: $text).padding(.horizontal, 12)
            .safeAreaInset(edge: .top) { Text("One button per line, as “Name: instruction”. Example: “Numbers: List every number that was mentioned.”").font(.footnote).foregroundStyle(Theme.muted).padding(12) }
            .navigationTitle("Your own buttons").navigationBarTitleDisplayMode(.inline)
    }
}

private struct Licences: View {
    var body: some View {
        ScrollView {
            Text("""
            The question and button prompts are translated from Natively, originally developed by Natively AI Private Limited, under the Natively Personal Use Source License v1.0: personal, educational, research and non-commercial use only.

            Speech recognition: Whisper by OpenAI (MIT), WhisperKit by Argmax (MIT).
            Voice detection and speaker recognition: FluidAudio (Apache 2.0).
            """).padding(20)
        }
        .navigationTitle("Licences")
    }
}

/// Records ~20 seconds and keeps only the resulting voice fingerprint.
struct VoiceSample: View {
    @State private var capture: AudioCapture?
    @State private var level: Float = 0
    @State private var seconds = 0.0
    @State private var message = ""
    @State private var working = false
    @State private var saved = Prefs.voice != nil
    private static let length = 20.0
    private static let text = "This morning I packed my bag, checked the calendar and walked to the station. The train was a little late, so I had time for a coffee and a look at the news. Later we will talk about the plan for next week, who takes which part, and what still has to be decided before Friday."

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Hold the iPhone as you would in a meeting and read this aloud, or talk about anything for 20 seconds.").foregroundStyle(Theme.muted)
            Text(Self.text).font(.system(.title3, design: .serif)).card()
            if capture != nil { ProgressView(value: min(seconds, Self.length), total: Self.length); Waveform(levels: Array(repeating: level, count: 30)) }
            if working { ProgressView("Analysing") }
            if !message.isEmpty { Text(message).foregroundStyle(Theme.muted) }
            Spacer()
            Button(capture != nil ? "Cancel" : saved ? "Record again" : "Start") { capture == nil ? start() : cancel() }
                .buttonStyle(.borderedProminent).controlSize(.large).frame(maxWidth: .infinity).disabled(working || Session.shared.state != .idle)
            if saved, capture == nil { Button("Delete voice sample", role: .destructive) { Prefs.voice = nil; saved = false }.frame(maxWidth: .infinity) }
        }
        .padding(20).background(Theme.canvas).navigationTitle("Your voice").navigationBarTitleDisplayMode(.inline)
        .onDisappear(perform: cancel)
    }

    private func cancel() { capture?.stop(); capture = nil }

    private func start() {
        message = ""
        Task {
            guard await AVAudioApplication.requestRecordPermission() else { message = "Allow the microphone in Settings › Apps › MeetingNotes."; return }
            do {
                let url = FileManager.default.temporaryDirectory.appending(path: "voice.wav")
                let c = AudioCapture(wav: try WavFile(creating: url))
                c.onLevel = { level = $0; seconds = c.wav.seconds }
                try c.start(); capture = c; seconds = 0
                while capture === c, c.wav.seconds < Self.length { try await Task.sleep(for: .milliseconds(200)) }
                guard capture === c else { return }   // cancelled
                cancel(); working = true
                defer { working = false; try? FileManager.default.removeItem(at: url) }
                let wav = c.wav
                if let v = try await Task.detached(operation: { try await Voices.enroll(wav) }).value {
                    Prefs.voice = v; saved = true; message = "Saved. New meetings will recognise you."
                } else { message = "Too quiet. Move closer and try again." }
            } catch { cancel(); message = error.localizedDescription }
        }
    }
}

struct Onboarding: View {
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("meName") private var meName = ""
    @AppStorage("language") private var language = "de"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Put the iPhone on the table").font(.system(.title, design: .serif))
                        Text("MeetingNotes writes down who said what. Speech recognition runs on this iPhone and works offline.").foregroundStyle(Theme.muted)
                    }
                    .padding(.vertical, 8)   // inside the row: its rounded corners would clip the text
                    .listRowBackground(Color.clear)
                }
                Section { TextField("Your first name", text: $meName).textContentType(.givenName); LanguagePicker(language: $language) }
                Section {
                    Button("Get started") {
                        Task {
                            _ = await AVAudioApplication.requestRecordPermission()
                            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                            onboarded = true
                            _ = try? await ModelStore.shared.load()
                        }
                    }
                    .font(.headline).frame(maxWidth: .infinity).listRowBackground(Theme.beige).foregroundStyle(.primary)
                } footer: { Text("Downloads the speech models once, about 700 MB, so Wi-Fi is best. You can record right away; the text follows when they are ready.") }
            }
            .scrollContentBackground(.hidden).background(Theme.canvas)
        }
        .tint(Theme.accent)
    }
}
