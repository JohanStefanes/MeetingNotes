import AVFoundation
import MeetingCore

/// Microphone → 16 kHz mono WAV on disk. Survives calls, Siri and route changes: it pauses and carries on by itself.
final class AudioCapture {
    let wav: WavFile
    var onLevel: (Float) -> Void = { _ in }            // called on the main queue
    var onInterrupted: (Bool) -> Void = { _ in }       // true: iOS took the microphone away, false: it is back
    var onFailure: (String) -> Void = { _ in }

    private let engine = AVAudioEngine()
    private var observers: [NSObjectProtocol] = []
    private var wanted = false

    init(wav: WavFile) {
        self.wav = wav
        let c = NotificationCenter.default
        observers = [
            c.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in self?.interrupted(n) },
            c.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in self?.restart() },
            c.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in self?.restart() },
        ]
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func start() throws {
        let s = AVAudioSession.sharedInstance()
        // No Bluetooth option on purpose: for people around a table the iPhone's own microphones beat an AirPod's.
        try s.setCategory(.record, mode: .default)
        try? s.setPrefersNoInterruptionsFromSystemAlerts(true)   // a ringing phone shows a banner instead of stopping us
        try? s.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try s.setActive(true)
        try tap()
        wanted = true
    }

    func pause() {
        wanted = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    func stop() {
        pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func tap() throws {
        let input = engine.inputNode, from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(WavFile.rate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: from, to: to) else { throw CocoaError(.featureUnsupported) }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: from) { [weak self] buffer, _ in
            guard let self, let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * to.sampleRate / from.sampleRate) + 32) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = fed ? .noDataNow : .haveData
                defer { fed = true }
                return fed ? nil : buffer
            }
            guard out.frameLength > 0, let ch = out.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
            do { try self.wav.append(samples) } catch {
                DispatchQueue.main.async { self.onFailure("The recording can't be saved: \(error.localizedDescription)") }
            }
            let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
            let level = min(max((20 * log10(max(rms, 1e-6)) + 55) / 45, 0), 1)   // -55 … -10 dB → 0 … 1
            DispatchQueue.main.async { self.onLevel(level) }
        }
        engine.prepare()
        try engine.start()
    }

    private func interrupted(_ n: Notification) {
        guard wanted, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began { onInterrupted(true) } else { restart() }
    }

    private func restart() {
        guard wanted else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            engine.stop()
            try tap()
            onInterrupted(false)
        } catch { onInterrupted(true) }   // e.g. still in a phone call: the user resumes by hand
    }

    /// Compact copy to keep (AAC, ~25 MB per hour), checked against the original before that may be deleted.
    static func encode(_ wav: URL, to m4a: URL) throws {
        let temp = m4a.deletingLastPathComponent().appendingPathComponent(".\(m4a.lastPathComponent)")
        try? FileManager.default.removeItem(at: temp)
        let source = try AVAudioFile(forReading: wav)
        do {
            let target = try AVAudioFile(forWriting: temp, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: source.processingFormat.sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48000,
            ])
            let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: 1 << 16)!
            while source.framePosition < source.length {
                try source.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try target.write(from: buffer)
            }
        }   // closes the file
        let copy = try AVAudioFile(forReading: temp)
        let (a, b) = (Double(source.length) / source.fileFormat.sampleRate, Double(copy.length) / copy.fileFormat.sampleRate)
        guard abs(a - b) < 1 else { try? FileManager.default.removeItem(at: temp); throw CocoaError(.fileWriteUnknown) }
        try? FileManager.default.removeItem(at: m4a)
        try FileManager.default.moveItem(at: temp, to: m4a)
    }

    /// Any audio file (or video with sound) → the engine's WAV format.
    static func decode(_ file: URL, to wav: URL) throws -> WavFile {
        let source = try AVAudioFile(forReading: file), from = source.processingFormat
        let out = try WavFile(creating: wav)
        guard let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(WavFile.rate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: from, to: to) else { throw CocoaError(.fileReadCorruptFile) }
        let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: 1 << 15)!, output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 1 << 15)!
        while true {
            var failure: NSError?
            let status = converter.convert(to: output, error: &failure) { _, s in
                guard source.framePosition < source.length, (try? source.read(into: input)) != nil, input.frameLength > 0 else { s.pointee = .endOfStream; return nil }
                s.pointee = .haveData
                return input
            }
            if let failure { throw failure }
            if output.frameLength > 0 { try out.append(Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))) }
            if status != .haveData { break }
        }
        return out
    }
}
