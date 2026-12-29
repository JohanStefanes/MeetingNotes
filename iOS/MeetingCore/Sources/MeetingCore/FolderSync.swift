import Foundation

/// Two-way sync of meeting files between an app's own folder and the shared iCloud Drive folder. The iPhone and the
/// Mac app both run it, so each keeps a complete local copy and works offline. Audio stays on the device it was made on.
///
/// A state file remembers what both sides looked like after the last run; that tells an edit from a deletion.
/// When both sides changed, the newer file wins and the other version is kept in `<local>/.conflicts`.
public struct FolderSync: Sendable {
    public struct Result: Equatable, Sendable {
        public var changedLocally: [String] = []   // paths relative to the folder
        public var sent = 0, waiting = 0           // waiting: files iCloud is still downloading
        public init() {}
    }
    let local: URL, remote: URL, state: URL

    public init(local: URL, remote: URL, state: URL) { (self.local, self.remote, self.state) = (local, remote, state) }

    /// The iCloud Drive folder of the iPhone app as the (unsandboxed) Mac app sees it.
    public static let containerID = "iCloud.com.johankoller.MeetingNotes.mobile"
    public static let macFolder = "Library/Mobile Documents/iCloud~com~johankoller~MeetingNotes~mobile/Documents"

    private struct File { let url: URL, data: Data, modified: Date }

    /// Meetings, their summaries, photos and the dictionary.
    static func isSynced(_ path: String) -> Bool {
        let p = path.split(separator: "/")
        if p.contains(where: { $0.hasPrefix(".") }) { return false }
        if p.count == 1 { return path.hasSuffix(".md") || path.hasSuffix(".json") || path == "Wörterbuch.txt" }
        return p[0] == "shots" && path.hasSuffix(".jpg")
    }

    public func run() throws -> Result {
        let fm = FileManager.default
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        try fm.createDirectory(at: remote, withIntermediateDirectories: true)
        var known = (try? JSONDecoder().decode([String: UInt64].self, from: Data(contentsOf: state))) ?? [:]
        let (here, _) = try list(local), (there, pending) = try list(remote)
        var result = Result()
        result.waiting = pending.count

        // Many files gone at once is a signed-out iCloud or a moved folder, not someone deleting meetings: bring them back.
        func suspicious(_ side: [String: File], _ skip: Set<String>) -> Bool {
            let gone = known.keys.filter { side[$0] == nil && !skip.contains($0) }.count
            return gone > 5 && gone * 2 > known.count || gone > 0 && side.isEmpty
        }
        let keepLocal = suspicious(there, pending), keepRemote = suspicious(here, [])

        for path in Set(here.keys).union(there.keys).union(known.keys).subtracting(pending).sorted() {
            let l = here[path], r = there[path]
            let lh = l.map { Self.hash($0.data) }, rh = r.map { Self.hash($0.data) }, old = known[path]
            if lh == rh { known[path] = lh; continue }
            var takeRemote: Bool
            if lh == old { takeRemote = true } else if rh == old { takeRemote = false }          // one side changed
            else if l == nil { takeRemote = true } else if r == nil { takeRemote = false }        // an edit beats a deletion
            else { takeRemote = r!.modified > l!.modified; try keepConflict(path, takeRemote ? l! : r!) }
            if takeRemote, r == nil, keepLocal { takeRemote = false }
            if !takeRemote, l == nil, keepRemote { takeRemote = true }

            // changed while this ran (someone is typing): leave it for the next run instead of overwriting it
            guard (try? Data(contentsOf: (takeRemote ? local : remote).appendingPathComponent(path))).map(Self.hash) == (takeRemote ? lh : rh) else { continue }
            if takeRemote {
                if let r { try write(r, to: local, path) } else { try remove(l!.url) }
                known[path] = rh
                result.changedLocally.append(path)
            } else {
                if let l { try write(l, to: remote, path) } else { try remove(r!.url) }
                known[path] = lh
                result.sent += 1
            }
        }
        try fm.createDirectory(at: state.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(known).write(to: state, options: .atomic)
        return result
    }

    private func list(_ folder: URL) throws -> (files: [String: File], pending: Set<String>) {
        let fm = FileManager.default
        var files: [String: File] = [:], pending = Set<String>()
        let base = folder.resolvingSymlinksInPath().path + "/"
        for dir in ["", "shots"] {
            let root = dir.isEmpty ? folder : folder.appendingPathComponent(dir)
            guard dir.isEmpty || fm.fileExists(atPath: root.path) else { continue }
            var urls = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            if !dir.isEmpty { urls = urls.flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] } }
            for url in urls {
                var path = url.resolvingSymlinksInPath().path.replacingOccurrences(of: base, with: "").precomposedStringWithCanonicalMapping
                var offline = false
                let name = url.lastPathComponent
                if name.hasPrefix("."), name.hasSuffix(".icloud") {   // placeholder of a file that isn't downloaded
                    path = (path as NSString).deletingLastPathComponent.isEmpty ? "" : (path as NSString).deletingLastPathComponent + "/"
                    path += name.dropFirst().dropLast(7).precomposedStringWithCanonicalMapping
                    offline = true
                }
                guard Self.isSynced(path) else { continue }
                #if canImport(Darwin)
                if let s = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus, s == .notDownloaded { offline = true }
                if offline { try? fm.startDownloadingUbiquitousItem(at: url) }
                #endif
                // unreadable is not the same as deleted: leave such a file alone this time
                guard !offline, let data = try? Data(contentsOf: url) else { pending.insert(path); continue }
                let date = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
                files[path] = File(url: url, data: data, modified: date ?? .distantPast)
            }
        }
        return (files, pending)
    }

    private func write(_ file: File, to folder: URL, _ path: String) throws {
        let target = folder.appendingPathComponent(path), fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try file.data.write(to: target, options: .atomic)
        try? fm.setAttributes([.modificationDate: file.modified], ofItemAtPath: target.path)
    }

    /// To the Trash where there is one (Mac); iCloud keeps deleted files for 30 days itself.
    private func remove(_ url: URL) throws {
        #if os(macOS)
        if (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil { return }
        #endif
        try FileManager.default.removeItem(at: url)
    }

    private func keepConflict(_ path: String, _ file: File) throws {
        let dir = local.appendingPathComponent(".conflicts")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(Int(Date().timeIntervalSince1970))-\(path.replacingOccurrences(of: "/", with: "-"))"
        try file.data.write(to: dir.appendingPathComponent(name))
    }

    /// FNV-1a: stable across launches, unlike Hasher.
    static func hash(_ d: Data) -> UInt64 {
        d.withUnsafeBytes { $0.reduce(0xcbf29ce484222325) { ($0 ^ UInt64($1)) &* 0x100000001b3 } }
    }
}
