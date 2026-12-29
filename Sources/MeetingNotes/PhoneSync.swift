import AppKit
import MeetingCore

/// Meetings of the iPhone app: both apps sync their own folder with the same iCloud Drive folder (iOS/README.md).
/// Does nothing until the iPhone app has created that folder.
@MainActor
enum PhoneSync {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(FolderSync.macFolder)
    static var isAvailable: Bool { FileManager.default.fileExists(atPath: folder.path) }
    private static var timer: Timer?, running = false

    static func start() {
        run()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in MainActor.assumeIsolated { run() } }
        timer?.tolerance = 10
    }

    /// Changes land in ~/Meetings, whose folder watch then updates the list and the vault.
    private static func run() {
        guard !running, UserDefaults.standard.object(forKey: "phoneSync") as? Bool ?? true, isAvailable else { return }
        running = true
        let home = FileManager.default.homeDirectoryForCurrentUser
        let sync = FolderSync(local: home.appendingPathComponent("Meetings"), remote: folder,
                              state: home.appendingPathComponent("Library/Application Support/MeetingNotes/phone-sync.json"))
        Task.detached(priority: .utility) {
            var problem: String?
            do { _ = try sync.run() } catch { problem = error.localizedDescription }
            await MainActor.run {
                running = false
                if let problem { Recorder.log("iPhone-Abgleich: \(problem)") }
            }
        }
    }
}
