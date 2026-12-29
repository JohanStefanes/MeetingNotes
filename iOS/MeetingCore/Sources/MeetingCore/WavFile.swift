import Foundation

/// Mono 16 kHz 16-bit WAV written while recording. Its header is refreshed every few seconds, so a crash or an empty
/// battery costs at most the last moments of a meeting, and utterances are read back from disk instead of kept in RAM.
public final class WavFile: @unchecked Sendable {   // guarded by `lock`
    public static let rate = 16000
    private static let header = 44
    public let url: URL
    private let handle: FileHandle
    private let lock = NSLock()
    private var samples = 0, synced = 0

    public init(creating url: URL) throws {
        try Data().write(to: url)
        self.url = url
        handle = try FileHandle(forUpdating: url)
        try handle.write(contentsOf: Self.headerData(samples: 0))
    }

    /// Opens an existing recording of this app; whatever audio follows the header counts, even if the header is stale.
    public init(opening url: URL) throws {
        self.url = url
        handle = try FileHandle(forUpdating: url)
        samples = max(0, (Int(try handle.seekToEnd()) - Self.header) / 2)
        try syncHeader()
    }

    public var count: Int { lock.withLock { samples } }
    public var seconds: Double { Double(count) / Double(Self.rate) }

    public func append(_ audio: [Float]) throws {
        let pcm = audio.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
        try lock.withLock {
            try handle.seek(toOffset: UInt64(Self.header + samples * 2))
            try handle.write(contentsOf: pcm.withUnsafeBytes { Data($0) })
            samples += pcm.count
            if samples - synced > Self.rate * 5 { try syncHeader() }
        }
    }

    public func read(_ range: Range<Int>) throws -> [Float] {
        try lock.withLock {
            let r = range.clamped(to: 0..<samples)
            guard !r.isEmpty else { return [] }
            try handle.seek(toOffset: UInt64(Self.header + r.lowerBound * 2))
            let data = try handle.read(upToCount: r.count * 2) ?? Data()
            return data.withUnsafeBytes { raw in
                (0..<raw.count / 2).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
            }
        }
    }

    public func close() throws { try lock.withLock { try syncHeader(); try handle.close() } }

    private func syncHeader() throws {
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Self.headerData(samples: samples))
        synced = samples
    }

    private static func headerData(samples: Int) -> Data {
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(truncatingIfNeeded: v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d += Data("RIFF".utf8); u32(36 + samples * 2); d += Data("WAVEfmt ".utf8)
        u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d += Data("data".utf8); u32(samples * 2)
        return d
    }
}
