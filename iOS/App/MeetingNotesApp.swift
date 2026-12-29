import AppIntents
import MeetingCore
import SwiftUI
import UserNotifications

@main
struct MeetingNotesApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    init() {
        RecordingControl.start = { try await Session.shared.startThrowing() }
        RecordingControl.stop = { Session.shared.stop() }
        RecordingControl.togglePause = { Session.shared.togglePause() }
        #if DEBUG
        Demo.prepare()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            MeetingList()
                .tint(Theme.accent)
                .onOpenURL { url in Task { await Session.shared.importAudio(url) } }   // "Open with" / share from Voice Memos
        }
        .onChange(of: phase, initial: true) { _, p in
            Session.shared.setVisible(p == .active)
            guard p == .active else { return }
            Session.shared.recover()
            Library.shared.refresh()
            Session.shared.resumeJobs()
            CloudSync.shared.start()
            CalendarContext.shared.scheduleReminders()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ app: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = Notifier.shared
        return true
    }

    func applicationDidReceiveMemoryWarning(_ app: UIApplication) {
        if Session.shared.state == .idle, Session.shared.stages.isEmpty { ModelStore.shared.unload() }
    }
}

struct RecordShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartRecordingIntent(), phrases: ["Record a meeting with \(.applicationName)", "Start \(.applicationName)"],
                    shortTitle: "Record Meeting", systemImageName: "waveform")
    }
}
