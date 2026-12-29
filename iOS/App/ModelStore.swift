import MeetingEngine
import SwiftUI

/// Downloads (once, ~700 MB) and loads the speech models.
@MainActor @Observable
final class ModelStore {
    static let shared = ModelStore()
    enum State: Equatable { case missing, idle, downloading(Double), preparing, ready, failed(String) }
    private(set) var state: State
    private var task: Task<SpeechModels, Error>?
    private let folder = Library.support.appending(path: "models")

    init() {
        state = SpeechModels.isDownloaded(in: Library.support.appending(path: "models")) ? .idle : .missing
    }

    func load() async throws -> SpeechModels {
        if let task { return try await task.value }
        let first = state == .missing || { if case .failed = state { true } else { false } }()
        state = first ? .downloading(0) : .preparing
        let folder = self.folder
        let t = Task {
            let models = try await SpeechModels.load(in: folder) { p in
                Task { @MainActor in if case .downloading = self.state { self.state = p < 1 ? .downloading(p) : .preparing } }
            }
            var url = folder, v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? url.setResourceValues(v)
            if first { try? await Voices.prepare() }   // fetched now, so speaker recognition later works offline
            return models
        }
        task = t
        do {
            let m = try await t.value
            state = .ready
            return m
        } catch {
            task = nil
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    func unload() { if state == .ready { task = nil; state = .idle } }
}
