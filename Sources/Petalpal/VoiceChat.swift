import SwiftUI
import AVFoundation

/// Talk mode: you speak, Petal answers out loud. Half-duplex: the mic is ignored while Petal talks,
/// so it never hears itself.
@MainActor
final class VoiceChat: NSObject, ObservableObject {
    enum State { case off, starting, listening, thinking, speaking }
    @Published var state: State = .off
    @Published var heard = ""    // what you said
    @Published var reply = ""    // what Petal is saying
    @Published var level: Float = 0

    // supplied by AppState so Petal knows the selected project
    var context: () async -> String = { "" }
    var cwd: () -> String? = { nil }
    var tools: () -> [String] = { [] }

    private var mic: MicCapture?
    private var transcriber: LiveTranscriber?
    private let speaker = Speaker()
    private var finals = "", volatile = ""
    private var silence: Task<Void, Never>?
    private var history: [(said: String, replied: String)] = []
    private var spokenUpTo = 0, streaming = false
    nonisolated(unsafe) private var acceptingAudio = false // read on the audio thread

    override init() {
        super.init()
        speaker.onIdle = { [weak self] in
            guard let self, self.state == .speaking, !self.streaming else { return }
            self.backToListening()
        }
    }

    func toggle() { state == .off ? start() : stop() }

    /// Plays a sample after you pick a voice (only when not mid-conversation).
    func preview() {
        guard state == .off else { return }
        speaker.stop()
        speaker.speak("Hi, I'm Petal!")
    }

    func start() {
        guard state == .off else { return }
        state = .starting; heard = ""; reply = ""; history = []
        if VoiceSettings.kokoroVoice != nil { Kokoro.shared.warmUp() }
        Task {
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                reply = "I need microphone access. Turn it on in System Settings → Privacy → Microphone."
                state = .off
                return
            }
            do {
                let t = LiveTranscriber { [weak self] text, final in Task { @MainActor in self?.onSpeech(text, final: final) } }
                try await t.start()
                let m = MicCapture()
                try m.start { [weak self] buf in
                    guard let self, self.acceptingAudio else { return }
                    t.feed(buf)
                    let l = rmsLevel(buf)
                    Task { @MainActor in self.level = l }
                }
                transcriber = t; mic = m
                say(["Hi! I'm listening.", "Hey! What's up?", "Hi there. Ask me anything."].randomElement()!)
            } catch {
                reply = "Couldn't start the mic: \(error.localizedDescription)"
                state = .off
            }
        }
    }

    func stop() {
        silence?.cancel()
        speaker.stop()
        acceptingAudio = false; streaming = false
        mic?.stop(); mic = nil
        let t = transcriber; transcriber = nil
        Task { await t?.stop() }
        state = .off; level = 0
    }

    // MARK: Listening and turn-taking

    private func onSpeech(_ text: String, final: Bool) {
        guard state == .listening else { return }
        if final { finals += (finals.isEmpty ? "" : " ") + text; volatile = "" } else { volatile = text }
        heard = (finals + " " + volatile).trimmingCharacters(in: .whitespaces)
        // about a second of quiet = your turn is over
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            self?.endOfTurn()
        }
    }

    private func endOfTurn() {
        let said = heard
        guard state == .listening, !said.isEmpty else { return }
        acceptingAudio = false
        finals = ""; volatile = ""
        state = .thinking; reply = ""; spokenUpTo = 0; streaming = true
        let past = history.suffix(6).map { "User: \($0.said)\nPetal: \($0.replied)" }.joined(separator: "\n")
        Task {
            let ctx = await context()
            let prompt = """
            <project_context>
            \(String(ctx.prefix(8000)))
            </project_context>
            <conversation_so_far>
            \(past)
            </conversation_so_far>
            The user just said out loud: \(said)
            You are Petal, a cheerful little flower who lives on their Mac, talking back with your voice. Reply like a friend \
            in conversation: 1-3 short spoken sentences. No lists, markdown, URLs or emoji. Use the project or the web only if it helps.
            """
            do {
                let final = try await Brain.stream(prompt, cwd: cwd(), tools: tools()) { [weak self] text in
                    self?.speakNew(text, final: false)
                }
                speakNew(final, final: true)
                history.append((said, final))
            } catch {
                streaming = false
                say("Oops, I couldn't reach my brain. \(error.localizedDescription)")
            }
        }
    }

    // MARK: Speaking

    /// Speaks each finished sentence as soon as it streams in.
    private func speakNew(_ text: String, final: Bool) {
        guard state == .thinking || state == .speaking else { return }
        let chars = Array(text)
        if chars.count < spokenUpTo { spokenUpTo = 0 } // a new message started after a tool call
        reply = text
        let end = final ? chars.count - 1 : Self.lastSentenceEnd(chars, from: spokenUpTo)
        if let end, end >= spokenUpTo {
            let chunk = String(chars[spokenUpTo...end]).trimmingCharacters(in: .whitespacesAndNewlines)
            spokenUpTo = end + 1
            if !chunk.isEmpty { enqueue(chunk) }
        }
        if final {
            streaming = false
            if !speaker.isSpeaking { backToListening() }
        }
    }

    /// Index of the last sentence-ending mark (followed by a space or newline) at or after `from`.
    nonisolated static func lastSentenceEnd(_ chars: [Character], from: Int) -> Int? {
        var i = chars.count - 2
        while i >= from {
            if ".!?\n".contains(chars[i]) && (chars[i + 1] == " " || chars[i + 1] == "\n") { return i }
            i -= 1
        }
        return nil
    }

    private func say(_ s: String) {
        reply = s
        enqueue(s)
    }

    private func enqueue(_ s: String) {
        acceptingAudio = false
        state = .speaking
        speaker.speak(s)
    }

    private func backToListening() {
        guard state != .off else { return }
        heard = ""; finals = ""; volatile = ""
        state = .listening
        Task {
            try? await Task.sleep(for: .milliseconds(250)) // let the last word fade so the mic doesn't catch it
            if state == .listening { acceptingAudio = true }
        }
    }

}

/// Which voice Petal speaks with: Premium/Enhanced voices first, a "cute" pitch, and Apple's fun voices.
/// (Siri voices aren't available to apps outside Apple's own.)
enum VoiceSettings {
    static let funIDs = ["Princess", "Junior", "Bubbles", "Boing", "Kathy"].map { "com.apple.speech.synthesis.voice.\($0)" }
    static let pitches: [(name: String, value: Double)] = [("Normal", 1.0), ("Cute", 1.25), ("Extra Cute", 1.45)]

    private static var english: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
    }
    /// Premium / enhanced voices, best first.
    static var natural: [AVSpeechSynthesisVoice] {
        english.filter { $0.quality.rawValue >= AVSpeechSynthesisVoiceQuality.enhanced.rawValue }
            .sorted { ($0.quality.rawValue, $0.language == "en-US" ? 1 : 0) > ($1.quality.rawValue, $1.language == "en-US" ? 1 : 0) }
    }
    static var fun: [AVSpeechSynthesisVoice] { funIDs.compactMap(AVSpeechSynthesisVoice.init(identifier:)) }
    /// Used until you download a better voice.
    static var basic: AVSpeechSynthesisVoice? {
        english.first { $0.name == "Samantha" && $0.language == "en-US" } ?? english.first { $0.language == "en-US" } ?? english.first
    }
    /// What the Voice menu offers first.
    static var choices: [AVSpeechSynthesisVoice] { natural.isEmpty ? [basic].compactMap { $0 } : natural }

    /// "Siri · Riya (India)", "Simone (US)", "Superstar"
    static func label(_ v: AVSpeechSynthesisVoice) -> String {
        let region = Locale.current.localizedString(forRegionCode: String(v.language.suffix(2))) ?? v.language
        let id = v.identifier
        let tier = v.quality == .premium ? " · Premium" : v.quality == .enhanced ? " · Enhanced" : ""
        return funIDs.contains(id) ? v.name : "\(v.name) (\(region))\(tier)"
    }

    /// Saved choice; Kokoro's Heart by default once Kokoro is installed.
    @MainActor static var selectedID: String {
        UserDefaults.standard.string(forKey: "voiceID").flatMap { $0.isEmpty ? nil : $0 }
            ?? (Kokoro.installed ? "kokoro:af_heart" : (natural.first ?? basic)?.identifier ?? "")
    }
    /// The Kokoro voice to use, if one is selected and installed.
    @MainActor static var kokoroVoice: String? {
        let id = selectedID
        return id.hasPrefix("kokoro:") && Kokoro.installed ? String(id.dropFirst(7)) : nil
    }
    /// Apple voice: the selected one, or the fallback when Kokoro is in use.
    static var current: AVSpeechSynthesisVoice? {
        UserDefaults.standard.string(forKey: "voiceID").flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? natural.first ?? basic
    }
    static var pitch: Double {
        UserDefaults.standard.object(forKey: "voicePitch") as? Double ?? 1.25 // cute by default
    }

    static func utterance(_ text: String) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        u.voice = current
        u.rate = 0.52
        u.pitchMultiplier = Float(pitch)
        return u
    }
}
