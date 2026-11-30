import AVFoundation
import Foundation

/// Kokoro: free open-source neural voices, run by a small local server (scripts/kokoro_server.py)
/// that Petalpal starts once and keeps warm.
@MainActor
final class Kokoro {
    static let shared = Kokoro()
    nonisolated static let dir = ProjectStore.dir.appendingPathComponent("kokoro")
    static let voices: [(id: String, name: String)] = [
        ("af_heart", "Heart"), ("af_bella", "Bella"), ("af_nicole", "Nicole (soft)"), ("af_sky", "Sky"),
        ("af_nova", "Nova"), ("bf_emma", "Emma (UK)"), ("bf_lily", "Lily (UK)"),
    ]
    nonisolated static var installed: Bool {
        ["venv/bin/python", "server.py", "kokoro.onnx", "voices.bin"]
            .allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    private var process: Process?
    private var keepAlive: Pipe? // the server exits when this closes, so it never outlives Petalpal
    private var port: Int?
    private var starting: Task<Int, Error>?

    private func ensureRunning() async throws -> Int {
        if let port, process?.isRunning == true { return port }
        if let starting { return try await starting.value }
        let task = Task<Int, Error> {
            let p = Process(), stdin = Pipe(), stdout = Pipe()
            p.executableURL = Self.dir.appendingPathComponent("venv/bin/python")
            p.arguments = [Self.dir.appendingPathComponent("server.py").path]
            p.standardInput = stdin; p.standardOutput = stdout; p.standardError = FileHandle.nullDevice
            try p.run()
            process = p; keepAlive = stdin
            let timeout = Task { try await Task.sleep(for: .seconds(20)); p.terminate() }
            defer { timeout.cancel() }
            for try await line in stdout.fileHandleForReading.bytes.lines {
                if let port = Int(line) { self.port = port; return port }
            }
            throw Brain.Failure(message: "Kokoro didn't start")
        }
        starting = task
        defer { starting = nil }
        return try await task.value
    }

    /// Starts the server early so the first sentence isn't slow.
    func warmUp() { Task { _ = try? await ensureRunning() } }

    func synthesize(_ text: String, voice: String, speed: Double = 1.0) async throws -> Data {
        let port = try await ensureRunning()
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "voice": voice, "speed": speed])
        req.timeoutInterval = 30
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw Brain.Failure(message: "Kokoro: " + (String(data: data, encoding: .utf8) ?? "error"))
        }
        return data
    }

    /// Runs scripts/setup-kokoro.sh (bundled in the app, or next to the repo in dev builds).
    static func install() async throws {
        let script = Bundle.main.url(forResource: "setup-kokoro", withExtension: "sh")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/setup-kokoro.sh").standardized
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let p = Process(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = [script.path]
            p.standardOutput = FileHandle.nullDevice; p.standardError = err
            p.terminationHandler = { p in
                if p.terminationStatus == 0 { cont.resume() } else {
                    let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    cont.resume(throwing: Brain.Failure(message: "Kokoro setup failed: " + String(msg.suffix(200))))
                }
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }
}

/// Speaks text with the chosen voice: Kokoro when selected and installed, otherwise Apple's.
/// Queues sentences in order and calls `onIdle` when everything has been said.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    var onIdle: (() -> Void)?
    private let synth = AVSpeechSynthesizer()
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode(), pitch = AVAudioUnitTimePitch()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    private var pending = 0, generation = 0
    private var chain: Task<Void, Never>?

    var isSpeaking: Bool { synth.isSpeaking || pending > 0 }

    override init() {
        super.init()
        synth.delegate = self
        engine.attach(player); engine.attach(pitch)
        engine.connect(player, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
    }

    func speak(_ text: String) {
        if let voice = VoiceSettings.kokoroVoice { speakKokoro(text, voice: voice) } else { synth.speak(VoiceSettings.utterance(text)) }
    }

    func stop() {
        generation += 1
        chain?.cancel(); chain = nil
        synth.stopSpeaking(at: .immediate)
        player.stop()
        pending = 0
    }

    private func speakKokoro(_ text: String, voice: String) {
        pending += 1
        let gen = generation, previous = chain
        chain = Task {
            await previous?.value // keep sentences in order
            guard gen == generation else { return }
            do {
                let wav = try await Kokoro.shared.synthesize(text, voice: voice)
                guard gen == generation, let buffer = Self.pcm(wav, format: format) else { return finished(gen) }
                pitch.pitch = Float((VoiceSettings.pitch - 1) * 800) // "Cute" ≈ +200 cents
                if !engine.isRunning { try engine.start() }
                player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    Task { @MainActor in self?.finished(gen) }
                }
                if !player.isPlaying { player.play() }
            } catch {
                guard gen == generation else { return }
                synth.speak(VoiceSettings.utterance(text)) // Kokoro failed: fall back to Apple's voice
                finished(gen)
            }
        }
    }

    private func finished(_ gen: Int) {
        guard gen == generation else { return }
        pending = max(0, pending - 1)
        if !isSpeaking { onIdle?() }
    }

    /// 16-bit mono WAV from the Kokoro server → float buffer.
    nonisolated static func pcm(_ wav: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard wav.count > 44 else { return nil }
        let samples = (wav.count - 44) / 2
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples)), let out = buf.floatChannelData?[0] else { return nil }
        wav.withUnsafeBytes { raw in
            for i in 0..<samples { out[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: 44 + i * 2, as: Int16.self))) / 32768 }
        }
        buf.frameLength = AVAudioFrameCount(samples)
        return buf
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in if !isSpeaking { onIdle?() } }
    }
}
