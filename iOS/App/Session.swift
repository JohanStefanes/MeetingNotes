import ActivityKit
import AVFoundation
import MeetingCore
import MeetingEngine
import os
import SwiftUI
import UserNotifications

/// The running recording, and the work after it. Each recording is a job on disk (audio + what is done so far), so
/// a crash, an empty battery or a missing model never loses a meeting: the job simply continues at the next launch.
@MainActor @Observable
final class Session {
    static let shared = Session()
    enum State { case idle, recording, paused }
    enum Stage: Equatable { case waitingForModels, transcribing(Double), speakers, summarizing, failed(String) }

    struct Job: Codable {
        var id: String, title: String, started: Date
        var attendees: [String] = [], vocab = "", language = "de", people: Int?
        var notes = "", photos: [Photo] = [], segments: [MeetingCore.Segment] = [], upTo = 0.0
        var ended = false
        var lines: [Line] { segments.enumerated().map { Line(id: $0, start: $1.start.rounded(.down), text: $1.text) } }
    }

    private(set) var state = State.idle
    private(set) var job: Job?                       // the running recording
    private(set) var stages: [String: Stage] = [:]   // work still going on, by meeting
    private(set) var partial = ""
    private(set) var speaking = false
    private(set) var levels = [Float](repeating: 0, count: 40)
    private(set) var interrupted = false
    private(set) var stopAt: Date?                   // a stop by hand is pending until then
    var error: String?
    var finished: String?                            // meeting to open after a stop

    static let grace: TimeInterval = 4
    @ObservationIgnored private var capture: AudioCapture?
    @ObservationIgnored private var pendingStop: Task<Void, Never>?
    @ObservationIgnored private var activity: Activity<RecordingAttributes>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    private let flags = Flags()

    /// Read by the engine from its own threads.
    final class Flags: Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: (recording: "", visible: true))
        var recording: String { get { lock.withLock { $0.recording } } set { lock.withLock { $0.recording = newValue } } }
        var visible: Bool { get { lock.withLock { $0.visible } } set { lock.withLock { $0.visible = newValue } } }
    }

    var elapsed: TimeInterval { capture?.wav.seconds ?? 0 }
    var lines: [Line] { job?.lines ?? [] }
    var title: String { get { job?.title ?? "" } set { job?.title = newValue; saveSoon(); updateActivity() } }
    var notes: String { get { job?.notes ?? "" } set { job?.notes = newValue; saveSoon() } }
    var people: Int? { get { job?.people } set { job?.people = newValue; saveSoon() } }
    func setVisible(_ v: Bool) { flags.visible = v }

    // MARK: files

    private static let folder = Library.support.appending(path: "jobs")
    private static func dir(_ id: String) -> URL { folder.appending(path: id) }
    private static func wav(_ id: String) -> URL { dir(id).appending(path: "audio.wav") }
    func jobExists(_ id: String) -> Bool { FileManager.default.fileExists(atPath: Self.dir(id).path) }

    private static func save(_ job: Job) {
        try? JSONEncoder().encode(job).write(to: dir(job.id).appending(path: "job.json"), options: .atomic)
    }

    private func saveSoon() {
        saving?.cancel()
        saving = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled, let job { Self.save(job) } }
    }

    private func makeJob(title: String, date: Date = .now, event: CalendarContext.Event? = nil) throws -> Job {
        let date = Library.shared.freeDate(date)
        var j = Job(id: MeetingFile.stem(date: date, title: ""), title: title, started: date)
        j.attendees = event?.people ?? []
        // the title first: it often names the project
        j.vocab = Vocabulary.prompt(own: [title].filter { !$0.isEmpty } + Vocabulary.terms(Library.shared.dictionary), attendees: j.attendees)
        j.language = Prefs.language
        try FileManager.default.createDirectory(at: Self.dir(j.id), withIntermediateDirectories: true)
        Self.save(j)
        return j
    }

    // MARK: recording

    struct Failure: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

    func start() async {
        do { try await startThrowing() } catch { self.error = error.localizedDescription }
    }

    func startThrowing() async throws {
        guard state == .idle else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            throw Failure("MeetingNotes needs the microphone. Allow it in Settings › Apps › MeetingNotes.")
        }
        guard state == .idle else { return }
        let event = CalendarContext.shared.current()
        let j = try makeJob(title: event?.title ?? "", event: event)
        do {
            let c = AudioCapture(wav: try WavFile(creating: Self.wav(j.id)))
            c.onLevel = { [weak self] v in self?.levels.removeFirst(); self?.levels.append(v) }
            c.onInterrupted = { [weak self] on in self?.interruption(on) }
            c.onFailure = { [weak self] msg in self?.error = msg; self?.stop() }
            try c.start()
            capture = c
        } catch {
            try? FileManager.default.removeItem(at: Self.dir(j.id))
            throw Failure("The recording couldn't start: \(error.localizedDescription)")
        }
        job = j; partial = ""; speaking = false; interrupted = false; error = nil
        flags.recording = j.id
        state = .recording
        startActivity()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        run(j)
    }

    func togglePause() {
        cancelStop()
        switch state {
        case .recording: capture?.pause(); state = .paused; levels = levels.map { _ in 0 }
        case .paused:
            do { try capture?.start(); state = .recording; interrupted = false } catch { self.error = "The microphone is still in use: \(error.localizedDescription)" }
        case .idle: break
        }
        updateActivity()
    }

    private func interruption(_ on: Bool) {
        guard state == .recording, on != interrupted else { return }
        interrupted = on
        if on {
            levels = levels.map { _ in 0 }
            Notifier.send("Recording interrupted", "Another app or a call is using the microphone. The recording continues when it is free.", id: "interrupted")
        } else { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["interrupted"]) }
        updateActivity()
    }

    /// After a call the app may have slept through the "microphone is free" message.
    func recover() { if state == .recording, interrupted { capture?.restart() } }

    /// Stop by hand: recording goes on for a few seconds in which "Keep recording" takes it back.
    func requestStop() {
        guard state != .idle, stopAt == nil else { return }
        stopAt = .now + Self.grace
        pendingStop = Task { try? await Task.sleep(for: .seconds(Self.grace)); if !Task.isCancelled { stop() } }
    }

    func cancelStop() { pendingStop?.cancel(); pendingStop = nil; stopAt = nil }

    func stop() {
        cancelStop()
        guard state != .idle, var j = job, let c = capture else { return }
        c.stop()
        j.ended = true
        saving?.cancel(); Self.save(j)
        capture = nil; job = nil; state = .idle; partial = ""; levels = levels.map { _ in 0 }
        endActivity()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        // the meeting exists from here on; text and speakers fill in
        writeFile(j)
        stages[j.id] = .transcribing(j.upTo / max(c.wav.seconds, 1))
        ended[j.id] = j
        finished = j.id
        flags.recording = ""   // last: lets the engine finish
    }

    func addPhoto(_ jpeg: Data) {
        guard let j = job else { return }
        let photo = Photo(time: elapsed.rounded(.down), path: "shots/\(j.id)/\(Int(elapsed)).jpg")
        let url = Library.shared.folder.appending(path: photo.path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try jpeg.write(to: url)
            job?.photos.append(photo); saveSoon()
        } catch { self.error = "The photo couldn't be saved: \(error.localizedDescription)" }
    }

    // MARK: imported audio

    func importAudio(_ file: URL) async {
        do {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let made = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            var j = try makeJob(title: file.deletingPathExtension().lastPathComponent, date: made)
            j.ended = true
            let target = Self.wav(j.id)
            do { try await Task.detached { _ = try AudioCapture.decode(file, to: target) }.value } catch {
                try? FileManager.default.removeItem(at: Self.dir(j.id)); throw error
            }
            Self.save(j); writeFile(j)
            ended[j.id] = j; finished = j.id
            run(j)
        } catch { self.error = "This file couldn't be imported: \(error.localizedDescription)" }
    }

    // MARK: from audio to meeting

    @ObservationIgnored private var ended: [String: Job] = [:]   // stopped, still being worked on
    @ObservationIgnored private var queue: Task<Void, Never>?

    func resumeJobs() {
        for dir in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] {
            guard let data = try? Data(contentsOf: dir.appending(path: "job.json")), var j = try? JSONDecoder().decode(Job.self, from: data),
                  j.id != job?.id, stages[j.id] == nil else { continue }
            guard FileManager.default.fileExists(atPath: Self.wav(j.id).path) else { try? FileManager.default.removeItem(at: dir); continue }
            if !j.ended || Library.shared[j.id] == nil { j.ended = true; Self.save(j); writeFile(j) }   // the app was killed while recording
            ended[j.id] = j
            run(j)
        }
    }

    func retry(_ id: String) { stages[id] = nil; resumeJobs() }

    private func writeFile(_ j: Job) {
        guard Library.shared[j.id] == nil else { return }
        let stem = MeetingFile.stem(date: j.started, title: j.title)
        let md = MeetingFile.build(stem: stem, audio: "audio/\(j.id).m4a", attendees: j.attendees, lines: j.lines, notes: j.notes)
        Library.shared.create(id: j.id, title: j.title, content: MeetingFile.settingPhotos(j.photos, in: md))
    }

    /// One meeting at a time uses the models, a running recording included.
    private func run(_ j: Job) {
        if j.ended { stages[j.id] = .transcribing(0) }
        let before = queue
        queue = Task {
            await before?.value
            await process(j.id, live: !j.ended)
        }
    }

    private func current(_ id: String) -> Job? { job?.id == id ? job : ended[id] }

    private func process(_ id: String, live: Bool) async {
        let background = BackgroundTime()   // finish in the ~30 s iOS allows; else it continues when the app is opened
        defer { background.end() }
        do {
            guard let start = current(id) else { return }
            if ModelStore.shared.state != .ready, start.ended { stages[id] = .waitingForModels }
            let models = try await ModelStore.shared.load()
            let wav = try live ? (capture?.wav ?? WavFile(opening: Self.wav(id))) : WavFile(opening: Self.wav(id))
            let (events, feed) = AsyncStream.makeStream(of: Transcription.Event.self)
            let engine = Transcription(models: models, wav: wav, mainLanguage: start.language, vocab: start.vocab) { feed.yield($0) }
            let flags = self.flags
            let work = Task {
                defer { feed.finish() }
                try await engine.run(from: start.upTo, isRecording: { flags.recording == id }, wantsPartials: {
                    flags.recording == id && flags.visible && ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
                })
            }
            for await e in events { handle(e, id, total: wav.seconds) }
            try await work.value

            guard let j = ended[id] else { return }
            let words = j.segments.reduce(0) { $0 + $1.text.split(separator: " ").count }
            if words < 3, wav.seconds < 60, Library.shared[id].map({ $0.notes.isEmpty && $0.photos.isEmpty }) ?? true {
                Library.shared.delete(id); forget(id)
                error = "No speech was recognised, so nothing was saved."
                return
            }
            Library.shared.update(id) { MeetingFile.replacingTranscript(in: $0, with: j.lines) }   // text first: never lose it
            Library.saveSegments(j.segments, id)

            stages[id] = .speakers
            let url = Self.wav(id), audio = Library.shared.folder.appending(path: "audio/\(id).m4a")
            do {
                let lines = try await Self.label(url, j.segments, people: j.people)
                Library.shared.update(id) { MeetingFile.replacingTranscript(in: $0, with: lines) }
            } catch { self.error = "Speakers couldn't be recognised: \(error.localizedDescription)" }
            try await Task.detached { try AudioCapture.encode(url, to: audio) }.value
            forget(id)

            if Prefs.autoSummary { Task { await Assistant.shared.summarize(id) } }   // not in the queue: a new recording may be waiting
            Notifier.send("Transcript ready", Library.shared[id]?.title ?? "Meeting", id: id, meeting: id)
        } catch {
            if let j = current(id), !j.ended {   // live text failed (e.g. no models yet); the recording itself goes on
                try? await waitForStop(id)
                if let j = ended[id] { Self.save(j) }
            }
            stages[id] = .failed(error.localizedDescription)
        }
    }

    private func waitForStop(_ id: String) async throws { while job?.id == id { try await Task.sleep(for: .seconds(1)) } }

    private func forget(_ id: String) {
        ended[id] = nil; stages[id] = nil
        try? FileManager.default.removeItem(at: Self.dir(id))
    }

    private func handle(_ e: Transcription.Event, _ id: String, total: Double) {
        let live = job?.id == id
        switch e {
        case .speaking(let on): if live { speaking = on }
        case .partial(let t): if live { partial = t }
        case .segments(let s, let upTo):
            if live {
                job!.segments += s; job!.upTo = upTo; partial = ""
                Self.save(job!)
            } else if ended[id] != nil {
                ended[id]!.segments += s; ended[id]!.upTo = upTo
                Self.save(ended[id]!)
                stages[id] = .transcribing(min(1, upTo / max(total, 1)))
            }
        }
    }

    // MARK: speakers

    private static func label(_ wav: URL, _ segments: [MeetingCore.Segment], people: Int?) async throws -> [Line] {
        let voice = Prefs.voice, name = Prefs.myName
        return try await Task.detached {
            Speakers.lines(segments, turns: try await Voices.turns(wav, people: people), exact: people != nil, myVoice: voice, myName: name)
        }.value
    }

    /// "There were N people": assigns the speakers again and keeps the names already given.
    func relabel(_ id: String, people: Int?) async {
        guard stages[id] == nil, let audio = Library.shared.audio(id), let segments = Library.loadSegments(id) else { return }
        stages[id] = .speakers
        defer { stages[id] = nil }
        let temp = FileManager.default.temporaryDirectory.appending(path: "\(id).wav")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            try await Task.detached { try AudioCapture.decode(audio, to: temp).close() }.value
            let lines = try await Self.label(temp, segments, people: people)
            Library.shared.update(id) { MeetingFile.replacingTranscript(in: $0, with: Speakers.keepingNames(from: MeetingFile.lines($0), in: lines)) }
        } catch { self.error = "Speakers couldn't be recognised: \(error.localizedDescription)" }
    }

    func setStage(_ s: Stage?, _ id: String) { stages[id] = s }

    // MARK: Lock Screen

    private var content: ActivityContent<RecordingAttributes.ContentState> {
        .init(state: .init(title: job?.title.nonEmpty ?? "Meeting", paused: state == .paused || interrupted, elapsed: elapsed, since: .now), staleDate: nil)
    }
    private func startActivity() {
        for old in Activity<RecordingAttributes>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }
        activity = try? Activity.request(attributes: RecordingAttributes(), content: content)
    }
    private func updateActivity() { let c = content; Task { await activity?.update(c) } }
    private func endActivity() { let a = activity; activity = nil; Task { await a?.end(nil, dismissalPolicy: .immediate) } }

    #if DEBUG
    func demo(_ j: Job, partial: String) {
        job = j; state = .recording; self.partial = partial; speaking = true
        levels = (0..<40).map { 0.25 + 0.6 * abs(sin(Float($0) * 0.7)) }
    }
    #endif
}

/// Keeps the app running for a moment after it left the screen.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.end() } } }
    func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
}
