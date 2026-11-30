import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import SwiftUI

// Pictures of the call window while recording: ⌃⌥S on demand, and (opt-in) automatically when the picture changes
// and then holds still for one tick — a new slide. Moving video (faces) never holds still, so it isn't captured.
// Files: ~/Meetings/shots/<start stamp>/<seconds>.jpg, listed in the meeting's "## Screenshots" section.
@MainActor
final class Screenshots: ObservableObject {
    struct Shot: Identifiable, Equatable {
        let t: Double   // seconds since recording start, like the transcript timestamps
        let url: URL
        var id: URL { url }
    }

    @Published var shots: [Shot] = []   // of the running or the opened meeting
    private var dir: URL?
    private var started = Date()
    private var callApp: String?
    private var timer: Timer?
    private var saved: [UInt8]?      // thumbnail of the last saved shot
    private var previous: [UInt8]?   // thumbnail of the last tick
    private var lastSave = Date.distantPast
    private var busy = false

    func start(dir: URL, started: Date, callApp: String?, auto: Bool) {
        self.dir = dir; self.started = started; self.callApp = callApp
        shots = []; saved = nil; previous = nil; lastSave = .distantPast
        registerHotKey(id: 2, key: kVK_ANSI_S) { Recorder.shared.shots.capture() }
        guard auto else { return }
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            Task { @MainActor in await Recorder.shared.shots.tick() }
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        unregisterHotKey(id: 2)
    }

    /// ⌃⌥S
    func capture() {
        guard dir != nil else { return }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            Recorder.shared.error = "Screenshot: Bildschirmaufnahme erlauben (Systemeinstellungen › Datenschutz & Sicherheit)."
            return
        }
        Task { await save() }
    }

    private func tick() async {
        guard !busy, dir != nil, let filter = await target(),
              let small = try? await grab(filter, width: 32, height: 18) else { return }
        let thumb = Self.gray(small)
        defer { previous = thumb }
        guard let prev = previous, Self.changed(prev, thumb) < 0.02 else { return }   // still moving
        if let s = saved, Self.changed(s, thumb) < 0.15 { return }                    // same slide as last shot
        guard Date().timeIntervalSince(lastSave) > 10 else { return }
        await save(filter)
    }

    private func save(_ known: SCContentFilter? = nil) async {
        guard !busy, let dir else { return }
        busy = true; defer { busy = false }
        let t = Date().timeIntervalSince(started)
        do {
            var filter = known
            if filter == nil { filter = await target() }
            guard let filter else { throw Failure("kein Fenster") }
            let scale = CGFloat(filter.pointPixelScale)
            let image = try await grab(filter, width: Int(filter.contentRect.width * scale), height: Int(filter.contentRect.height * scale))
            guard let jpg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
            else { throw Failure("JPEG") }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("\(Int(t)).jpg")
            try jpg.write(to: url)
            saved = Self.gray(image); lastSave = Date()
            shots.removeAll { $0.url == url }
            shots.append(Shot(t: t, url: url))
            if known == nil { NSSound(named: "Purr")?.play() }   // only a key press needs feedback
        } catch {
            Recorder.log("Screenshot fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    /// The call app's biggest on-screen window, else the main display without our own windows.
    private func target() async -> SCContentFilter? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return nil }
        if let app = callApp, let w = content.windows
            .filter({ $0.owningApplication?.bundleIdentifier == app && $0.windowLayer == 0 && $0.frame.width > 200 })
            .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
            return SCContentFilter(desktopIndependentWindow: w)
        }
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
        else { return nil }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        return SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
    }

    private func grab(_ filter: SCContentFilter, width: Int, height: Int) async throws -> CGImage {
        let config = SCStreamConfiguration()
        config.width = max(1, width); config.height = max(1, height)
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    // MARK: change detection

    /// 32×18 grayscale pixels of any image.
    nonisolated static func gray(_ image: CGImage) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 32 * 18)
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 32,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            ctx?.interpolationQuality = .medium
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 18))
        }
        return px
    }

    /// Share of pixels that differ noticeably (0…1).
    nonisolated static func changed(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        return Double(zip(a, b).filter { abs(Int($0) - Int($1)) > 24 }.count) / Double(a.count)
    }

    // MARK: meeting file

    /// "## Screenshots" body: "- [00:12:34] ![](shots/1731234567/754.jpg)", paths relative to ~/Meetings.
    static func section(_ shots: [Shot], relativeTo base: URL) -> String {
        shots.sorted { $0.t < $1.t }.map { s in
            let t = Int(s.t)
            let rel = s.url.path.replacingOccurrences(of: base.path + "/", with: "")
            return String(format: "- [%02d:%02d:%02d] ![](%@)", t / 3600, t / 60 % 60, t % 60, rel)
        }.joined(separator: "\n")
    }

    static func parse(_ content: String, base: URL) -> [Shot] {
        let re = try! NSRegularExpression(pattern: #"^- \[(\d+):(\d+):(\d+)\] !\[\]\((.+)\)\s*$"#)
        return Recorder.section("Screenshots", in: content).components(separatedBy: "\n").compactMap { line in
            let ns = line as NSString
            guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
            let num = { (i: Int) in Double(ns.substring(with: m.range(at: i))) ?? 0 }
            return Shot(t: num(1) * 3600 + num(2) * 60 + num(3), url: base.appendingPathComponent(ns.substring(with: m.range(at: 4))))
        }
    }

    func load(_ md: URL) {
        shots = Self.parse((try? String(contentsOf: md, encoding: .utf8)) ?? "", base: md.deletingLastPathComponent())
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }
}

/// One screenshot in the transcript; a click opens it in Preview.
struct ShotView: View {
    let shot: Screenshots.Shot
    let time: String
    @State private var image: NSImage?

    var body: some View {
        Button { NSWorkspace.shared.open(shot.url) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
                    else { Color.secondary.opacity(0.1).aspectRatio(16 / 9, contentMode: .fit) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Label(time, systemImage: "camera").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 420, alignment: .leading)
        }
        .buttonStyle(PressStyle()).padding(.vertical, 6)
        .help("In Vorschau öffnen").accessibilityLabel("Screenshot \(time)")
        .task(id: shot.url) {
            let url = shot.url
            image = await Task.detached { NSImage(contentsOf: url) }.value
        }
    }
}
