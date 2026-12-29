import ActivityKit
import AppIntents
import SwiftUI

/// Lock Screen and Dynamic Island state of a running recording (compiled into the app and the widget).
struct RecordingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var paused: Bool
        var elapsed: TimeInterval    // audio recorded when this state was made
        var since: Date              // … and when that was
        var timerStart: Date { since.addingTimeInterval(-elapsed) }
    }
}

/// The app fills these in at launch; the system runs the intents below in the app's process.
@MainActor enum RecordingControl {
    static var start: () async throws -> Void = {}
    static var stop: () -> Void = {}
    static var togglePause: () -> Void = {}
}

struct StartRecordingIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Start Recording"
    static let description = IntentDescription("Records a meeting and transcribes it on this iPhone.")

    @MainActor func perform() async throws -> some IntentResult {
        try await RecordingControl.start()
        return .result()
    }
}

struct StopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Recording"

    @MainActor func perform() async throws -> some IntentResult {
        RecordingControl.stop()
        return .result()
    }
}

/// Also an AudioRecordingIntent: only that may switch the microphone back on while the iPhone is locked.
struct PauseRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or Resume Recording"

    @MainActor func perform() async throws -> some IntentResult {
        RecordingControl.togglePause()
        return .result()
    }
}
