import AVFoundation
import EventKit
import MeetingCore
import SwiftUI
import UserNotifications

// MARK: calendar

/// Names a recording after the event running now, and reminds you when a meeting with other people starts.
@MainActor
final class CalendarContext {
    static let shared = CalendarContext()
    struct Event { let title: String, people: [String] }
    private let store = EKEventStore()

    func allow() async -> Bool {
        let ok = (try? await store.requestFullAccessToEvents()) ?? false
        if ok { store.reset() }   // a store made before the grant sees no events
        return ok
    }

    private var usable: Bool { Prefs.calendar && EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Started and not over, or starting within 10 minutes; the one starting closest to now.
    func current(at now: Date = .now) -> Event? {
        guard usable else { return nil }
        return events(from: now.addingTimeInterval(-6 * 3600), to: now.addingTimeInterval(600)).filter { $0.endDate > now }
            .min { abs($0.startDate.timeIntervalSince(now)) < abs($1.startDate.timeIntervalSince(now)) }
            .map { Event(title: $0.title ?? "", people: Self.people($0)) }
    }

    func scheduleReminders() {
        let center = UNUserNotificationCenter.current()
        let upcoming = usable ? events(from: .now, to: .now.addingTimeInterval(7 * 86400)).filter { $0.startDate > .now && !Self.people($0).isEmpty }.prefix(40) : []
        center.getPendingNotificationRequests { old in
            center.removePendingNotificationRequests(withIdentifiers: old.map(\.identifier).filter { $0.hasPrefix("event-") })
            for e in upcoming {
                let c = UNMutableNotificationContent()
                c.title = e.title ?? "Meeting"; c.body = "Starting now. Tap to record."; c.sound = .default; c.userInfo = ["record": true]
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: e.startDate)
                center.add(UNNotificationRequest(identifier: "event-\(e.calendarItemIdentifier)-\(e.startDate.timeIntervalSince1970)", content: c,
                                                 trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
            }
        }
    }

    private func events(from: Date, to: Date) -> [EKEvent] {
        store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
            .filter { e in !e.isAllDay && e.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined }
    }

    /// Other people invited: no rooms or mailing lists, and not you.
    private static func people(_ e: EKEvent) -> [String] {
        (e.attendees ?? []).filter { !$0.isCurrentUser && ($0.participantType == .person || $0.participantType == .unknown) }
            .compactMap(\.name).filter { !$0.contains("@") }
    }
}

// MARK: notifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    static func send(_ title: String, _ body: String, id: String, meeting: String? = nil) {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        if let meeting { c.userInfo = ["meeting": meeting] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let info = r.notification.request.content.userInfo
        let meeting = info["meeting"] as? String, record = info["record"] as? Bool ?? false
        await MainActor.run {
            if let meeting { Session.shared.finished = meeting }
            if record { Task { await Session.shared.start() } }
        }
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}

// MARK: iCloud

/// Keeps the meetings in step with the Mac through iCloud Drive while the app is running.
@MainActor @Observable
final class CloudSync {
    static let shared = CloudSync()
    private(set) var status = ""
    @ObservationIgnored private var query: NSMetadataQuery?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false

    func start() {
        Library.shared.onChange = { [weak self] in self?.soon() }
        guard query == nil else { soon(); return }
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        q.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        for name in [Notification.Name.NSMetadataQueryDidUpdate, .NSMetadataQueryDidFinishGathering] {
            NotificationCenter.default.addObserver(forName: name, object: q, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.soon() } }
        }
        q.start(); query = q
        soon()
    }

    /// Waits for a pause in the changes, so typing notes doesn't sync on every keystroke.
    func soon() {
        pending?.cancel()
        pending = Task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled { await run() } }
    }

    private func run() async {
        guard Prefs.icloud else { status = "Off"; return }
        if running { again = true; return }
        running = true
        let background = BackgroundTime()
        let local = Library.shared.folder, state = Library.support.appending(path: "sync.json")
        let result: Result<FolderSync.Result?, Error> = await Task.detached {
            Result {
                guard let c = FileManager.default.url(forUbiquityContainerIdentifier: FolderSync.containerID) else { return nil }
                return try FolderSync(local: local, remote: c.appending(path: "Documents"), state: state).run()
            }
        }.value
        switch result {
        case .success(nil): status = "Not connected: iCloud Drive is off on this iPhone, or this version of the app was built without it."
        case .success(let r?):
            status = r.waiting > 0 ? "Downloading \(r.waiting) files…" : "Up to date · \(Date.now.formatted(date: .omitted, time: .shortened))"
            if !r.changedLocally.isEmpty { Library.shared.refresh() }
        case .failure(let e): status = "Sync failed: \(e.localizedDescription)"
        }
        background.end()
        running = false
        if again { again = false; soon() }
    }
}

// MARK: playback

@MainActor @Observable
final class Player: NSObject, AVAudioPlayerDelegate {
    private(set) var playing = false
    var time = 0.0
    private(set) var duration = 0.0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    func load(_ url: URL) {
        guard player == nil, let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.delegate = self; p.enableRate = true; player = p; duration = p.duration
    }

    func toggle() { playing ? pause() : play() }

    func play(from t: Double? = nil) {
        guard let player, Session.shared.state == .idle else { return }   // never take the audio session from a recording
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let t { player.currentTime = min(t, duration) }
        playing = player.play()
        ticker?.cancel()
        ticker = Task { while !Task.isCancelled, playing { time = player.currentTime; try? await Task.sleep(for: .milliseconds(200)) } }
    }

    func pause() { player?.pause(); playing = false; ticker?.cancel() }
    func seek(_ t: Double) { player?.currentTime = t; time = t }
    func setRate(_ r: Float) { player?.rate = r }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully ok: Bool) {
        Task { @MainActor in playing = false; time = 0 }
    }
}
