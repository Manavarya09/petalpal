import SwiftUI
import AVFoundation
import Combine

enum Mood: Equatable { case idle, listening, thinking, alert }

@MainActor
final class AppState: ObservableObject {
    enum Source: String { case call = "CALL", mic = "MIC", screenshot = "SHOT" }
    enum Tab: String, CaseIterable { case say = "Say this", facts = "Fact check", transcript = "Transcript" }

    struct Line: Identifiable { let id = UUID(); let source: Source; let text: String; var image: URL? = nil; let time = Date() }
    struct Card: Identifiable {
        var id = UUID(); var kind: String; var trigger: String
        var say = ""; var points: [String] = []; var pending = false; var error: String?
        let time = Date()
    }
    struct Fact: Identifiable, Decodable {
        var id = UUID()
        let claim: String; let speaker: String?; let verdict: String; let explanation: String; let correction: String?; let sources: [String]?
        enum CodingKeys: String, CodingKey { case claim, speaker, verdict, explanation, correction, sources }
    }

    // projects
    var persist = true // off for --snapshot so demo data never overwrites your projects
    @Published var projects: [Project] = ProjectStore.load() { didSet { if persist { ProjectStore.save(projects) } } }
    @Published var selectedID: UUID? = UUID(uuidString: UserDefaults.standard.string(forKey: "selected") ?? "")
    var selected: Project? { projects.first { $0.id == selectedID } }
    @Published var editingID: UUID?

    func select(_ id: UUID?) {
        selectedID = id
        UserDefaults.standard.set(id?.uuidString, forKey: "selected")
        Task { _ = await loadContext() } // warm up so the first answer is quick
    }

    // auto-detected project folders under a root you choose
    @Published var found: [String] = []
    @Published var scanning = false
    @Published var scanRoot: String = UserDefaults.standard.string(forKey: "scanRoot") ?? NSHomeDirectory() {
        didSet { UserDefaults.standard.set(scanRoot, forKey: "scanRoot"); scanProjects() }
    }
    /// Found folders that aren't added yet.
    var suggestions: [String] { let added = Set(projects.map(\.folder)); return found.filter { !added.contains($0) } }

    func scanProjects() {
        guard !scanning else { return }
        scanning = true
        let root = URL(fileURLWithPath: scanRoot)
        Task {
            found = await Task.detached { ProjectScanner.scan(root) }.value
            scanning = false
        }
    }

    @discardableResult
    func addFound(_ path: String) -> Project {
        let p = Project(name: (path as NSString).lastPathComponent, folder: path)
        projects.append(p)
        editingID = p.id
        return p
    }

    func removeProject(_ id: UUID) {
        projects.removeAll { $0.id == id }
        if editingID == id { editingID = nil }
        if selectedID == id { select(nil) }
    }

    func newProject() {
        let p = Project(name: "New Project")
        projects.append(p)
        editingID = p.id
        if selectedID == nil { select(p.id) }
    }

    // live state
    @Published var isListening = false
    @Published var startedAt: Date?
    @Published var lines: [Line] = []
    @Published var partial: [Source: String] = [:]
    @Published var cards: [Card] = []
    @Published var facts: [Fact] = []
    @Published var tab: Tab = .say
    @Published var micLevel: Float = 0
    @Published var callLevel: Float = 0
    @Published var thinking = 0
    @Published var alert = false
    @Published var showPicker = false
    @Published var notice: String?
    @Published var signedIn = true
    @Published var callAudioOn = false
    @Published var recording = false
    /// Live Assist: answers every question as soon as it's asked, newest answer shown large, optionally read aloud.
    @Published var liveAssist = false { didSet { if liveAssist && oldValue == false && !lines.isEmpty { suggest() } } }
    @Published var speakAnswers = UserDefaults.standard.bool(forKey: "speakAnswers") {
        didSet { UserDefaults.standard.set(speakAnswers, forKey: "speakAnswers"); if !speakAnswers { speech.stop() } }
    }
    private let speech = Speaker()
    @Published var kokoroInstalling = false

    /// One-click setup of the free Kokoro voices (runs scripts/setup-kokoro.sh).
    func installKokoro() {
        guard !kokoroInstalling else { return }
        kokoroInstalling = true
        notice = "Setting up Kokoro voices (about 200 MB). This takes a minute…"
        Task {
            do {
                try await Kokoro.install()
                UserDefaults.standard.set("kokoro:af_heart", forKey: "voiceID")
                notice = "Kokoro is ready. Petal now talks with the Heart voice. Change it in … → Voice."
                voice.preview()
            } catch { notice = error.localizedDescription }
            kokoroInstalling = false
        }
    }
    /// This meeting's folder in ~/Documents/Petalpal: transcript.md, screenshots/, recording.mov
    @Published var meetingDir: URL?
    private var recorder: MeetingRecorder?

    var mood: Mood {
        if alert { return .alert }
        if thinking > 0 { return .thinking }
        if isListening { return .listening }
        return .idle
    }

    private var context = "", contextFor: UUID?? = nil

    /// Project context, built off the main thread once per project and cached.
    func loadContext() async -> String {
        if contextFor == .some(selectedID), !context.isEmpty { return context }
        let p = selected, id = selectedID
        let built = await Task.detached { p.map(ContextBuilder.build) ?? "PROJECT: none (general meeting)" }.value
        if id == selectedID { context = built; contextFor = .some(id) }
        return built
    }
    private var mic: MicCapture?, system: SystemAudioCapture?
    private var micT: LiveTranscriber?, callT: LiveTranscriber?
    private var suggesting = false, suggestAgain = false, lastSuggest = Date.distantPast, wordsSinceSuggest = 0
    private var unchecked: [Line] = [], checking = false
    private var factTimer: Timer?

    /// Talk mode: speak to Petal, it answers out loud.
    let voice = VoiceChat()
    private var voiceSub: AnyCancellable?

    init() {
        Task { signedIn = await Brain.isSignedIn() }
        voiceSub = voice.objectWillChange.sink { [weak self] in self?.objectWillChange.send() } // panel reacts to Talk mode
        voice.context = { [weak self] in await self?.loadContext() ?? "" }
        voice.cwd = { [weak self] in self?.selected?.folder }
        voice.tools = { [weak self] in (self?.tools ?? []) + ["WebSearch"] }
        Task { _ = await loadContext() }
    }

    // MARK: Session

    func startTapped() { if isListening { Task { await stop() } } else { showPicker = true; scanProjects() } }

    func begin(with project: Project?) {
        showPicker = false
        voice.stop() // the meeting needs the mic
        select(project?.id)
        lines = []; cards = []; facts = []; partial = [:]; unchecked = []; notice = nil
        isListening = true; startedAt = Date()
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH.mm"
        let name = "\(df.string(from: startedAt!)) \(project?.name ?? "Meeting")".replacingOccurrences(of: "/", with: "-")
        meetingDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Petalpal").appendingPathComponent(name)
        Task {
            signedIn = await Brain.isSignedIn()
            _ = await loadContext()
            await startAudio()
        }
        factTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in Task { @MainActor in self?.factCheck() } }
    }

    private func startAudio() async {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            notice = "Microphone access denied. Enable Petalpal in System Settings → Privacy → Microphone."
            return
        }
        do {
            let mt = LiveTranscriber { [weak self] t, f in Task { @MainActor in self?.heard(t, final: f, from: .mic) } }
            try await mt.start()
            micT = mt
            let m = MicCapture()
            try m.start { [weak self] b in
                mt.feed(b)
                let l = rmsLevel(b)
                Task { @MainActor in self?.micLevel = l }
            }
            mic = m
        } catch { notice = "Mic/transcription failed: \(error.localizedDescription)" }

        do {
            let ct = LiveTranscriber { [weak self] t, f in Task { @MainActor in self?.heard(t, final: f, from: .call) } }
            try await ct.start()
            callT = ct
            let s = SystemAudioCapture()
            try await s.start { [weak self] b in
                ct.feed(b)
                let l = rmsLevel(b)
                Task { @MainActor in self?.callLevel = l }
            }
            system = s
            callAudioOn = true
        } catch {
            callAudioOn = false
            notice = "Call audio is off (mic still works). Allow Petalpal in System Settings → Privacy → Screen & System Audio Recording, then restart Petalpal."
        }
    }

    func stop() async {
        factTimer?.invalidate()
        if recording { await toggleRecording() }
        mic?.stop(); await system?.stop()
        await micT?.stop(); await callT?.stop()
        mic = nil; system = nil; micT = nil; callT = nil
        isListening = false; micLevel = 0; callLevel = 0; callAudioOn = false
        saveTranscript()
    }

    // MARK: Transcript

    private func heard(_ text: String, final: Bool, from src: Source) {
        guard isListening else { return }
        guard final else { partial[src] = text; return }
        partial[src] = nil
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let line = Line(source: src, text: t)
        lines.append(line); unchecked.append(line)
        wordsSinceSuggest += t.split(separator: " ").count
        let since = Date().timeIntervalSince(lastSuggest)
        let busyTalk = liveAssist ? (wordsSinceSuggest > 25 && since > 12) : (wordsSinceSuggest > 70 && since > 40)
        if Self.isQuestion(t) || busyTalk { suggest() }
    }

    static func isQuestion(_ s: String) -> Bool {
        let l = s.lowercased()
        if l.contains("?") { return true }
        let starts = ["what", "how", "why", "when", "where", "who", "which", "can you", "could you", "do you", "does", "did", "are you", "is it", "is there", "will you", "would you", "should we", "any update", "thoughts", "tell me", "walk me", "explain"]
        return starts.contains { l.hasPrefix($0) }
    }

    func transcriptText(maxChars: Int = 4000) -> String {
        let all = lines.map { $0.source == .screenshot ? "[user took a screenshot]" : "[\($0.source.rawValue)] \($0.text)" }.joined(separator: "\n")
        let live = partial.map { "[\($0.key.rawValue), still speaking] \($0.value)" }.joined(separator: "\n")
        return String((all + "\n" + live).suffix(maxChars))
    }

    var tools: [String] { (selected?.folder.isEmpty ?? true) ? [] : ["Read", "Grep", "Glob"] }

    // MARK: Claude

    private static let format = """
    Keep it SHORT, it's read mid-call: 1-2 sentences, 30 words max. Then at most 2 supporting lines under 10 words each, \
    starting with "- ". Plain text, no headings or markdown.
    """

    /// Writes "what should I say" for the latest exchange (auto, or forced from the button).
    func suggest(force: Bool = false) {
        if suggesting && !force { suggestAgain = true; return }
        guard force || !lines.isEmpty else { return }
        suggesting = true; lastSuggest = Date(); wordsSinceSuggest = 0
        let asked = lines.last(where: { Self.isQuestion($0.text) })?.text ?? lines.last?.text ?? ""
        let transcript = transcriptText(), liveAssist = self.liveAssist
        runCard(kind: "answer", trigger: asked, tools: tools, visible: force, prompt: { ctx in """
        <project_context>
        \(ctx)
        </project_context>
        <transcript>
        \(transcript)
        </transcript>
        Look at the latest lines. If someone asked the user something, or the user is expected to respond, write what the user \
        should say out loud, in first person. Supporting lines are facts from the project. Only open project files if a needed detail is missing above.
        \(force ? "The user asked for help now, so always give your best answer."
            : liveAssist ? "Live Assist is on: if there's no question, suggest one useful thing the user could add. Only for small talk, reply exactly NONE."
            : "If nothing needs a reply, reply exactly NONE.")
        \(Self.format)
        """ }) { [weak self] in
            guard let self else { return }
            self.suggesting = false
            if self.suggestAgain { self.suggestAgain = false; self.suggest() }
        }
    }

    func catchUp() {
        let transcript = transcriptText(maxChars: 9000)
        runCard(kind: "catchup", trigger: "Catch-up", tools: [], visible: true, prompt: { ctx in """
        <project_context>
        \(String(ctx.prefix(6000)))
        </project_context>
        <transcript>
        \(transcript)
        </transcript>
        The user zoned out. Say what's being discussed right now. Supporting lines: key facts, decisions, \
        numbers, and anything that was asked of the user.
        \(Self.format)
        """ })
    }

    func ask(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let transcript = transcriptText()
        runCard(kind: "ask", trigger: q, tools: tools + ["WebSearch"], visible: true, prompt: { ctx in """
        <project_context>
        \(ctx)
        </project_context>
        <transcript>
        \(transcript)
        </transcript>
        The user typed this question to you: \(q)
        Answer directly, using the project, the transcript, and the web if needed. Supporting lines: details or source URLs.
        \(Self.format)
        """ })
    }

    func clearCards() { withAnimation(.snappy) { cards.removeAll { !$0.pending } } }

    /// Shows a card right away (when `visible`), streams the reply into it, and puts any error in the card.
    private func runCard(kind: String, trigger: String, tools: [String], visible: Bool,
                         prompt: @escaping (String) -> String, done: (() -> Void)? = nil) {
        thinking += 1
        let id = UUID()
        if visible {
            tab = .say
            withAnimation(.snappy) { cards.insert(Card(id: id, kind: kind, trigger: trigger, pending: true), at: 0) }
        }
        Task {
            defer { thinking -= 1; done?() }
            do {
                let text = try await Brain.stream(prompt(await loadContext()), cwd: selected?.folder, tools: tools) { [weak self] partial in
                    self?.fill(id, kind: kind, trigger: trigger, text: partial, pending: true, visible: visible)
                }
                fill(id, kind: kind, trigger: trigger, text: text, pending: false, visible: visible)
            } catch {
                let msg = error.localizedDescription
                if msg.lowercased().contains("auth") || msg.lowercased().contains("login") { signedIn = false }
                if let i = cards.firstIndex(where: { $0.id == id }) { cards[i].pending = false; cards[i].error = msg }
                else if visible { notice = msg }
            }
        }
    }

    private func fill(_ id: UUID, kind: String, trigger: String, text: String, pending: Bool, visible: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let i = cards.firstIndex { $0.id == id }
        let none = t.isEmpty || (pending ? "NONE".hasPrefix(t.uppercased()) : t.uppercased() == "NONE")
        if none {
            guard !pending, let i else { return }
            if visible { cards[i].say = "Nothing needs a reply right now."; cards[i].pending = false }
            else { withAnimation(.snappy) { _ = cards.remove(at: i) } }
            return
        }
        let (say, points) = Self.parse(t)
        var c = i.map { cards[$0] } ?? Card(id: id, kind: kind, trigger: trigger)
        c.say = say; c.points = points; c.pending = pending
        if let i { cards[i] = c } else { withAnimation(.snappy) { cards.insert(c, at: 0) } }
        if !pending && kind == "answer" && liveAssist && speakAnswers {
            speech.stop()
            speech.speak(say)
        }
    }

    /// Plain-text reply → (what to say, supporting points).
    static func parse(_ text: String) -> (String, [String]) {
        var say: [String] = [], points: [String] = []
        for raw in text.split(separator: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
            if l.isEmpty { continue }
            if let m = ["- ", "• ", "* "].first(where: { l.hasPrefix($0) }) { points.append(String(l.dropFirst(m.count))) }
            else if points.isEmpty { say.append(l) }
            else { points[points.count - 1] += " " + l }
        }
        return (say.joined(separator: " "), points)
    }

    /// Every 20s: verifies factual claims made since the last check, with live web search.
    private func factCheck() {
        guard !checking, unchecked.map({ $0.text.split(separator: " ").count }).reduce(0, +) >= 12 else { return }
        let batch = unchecked; unchecked = []
        checking = true
        let prompt = """
        <project_context>
        \(String(context.prefix(6000)))
        </project_context>
        <new_lines>
        \(batch.map { "[\($0.source.rawValue)] \($0.text)" }.joined(separator: "\n"))
        </new_lines>
        Find checkable factual claims in NEW_LINES: numbers, dates, names, technical facts, or statements about this project. \
        Ignore opinions, plans and small talk. Verify the important ones with WebSearch (or project files for project claims). \
        Return a JSON array, max 3 items: [{"claim": "...", "speaker": "CALL|MIC", "verdict": "true|false|misleading|unverified", \
        "explanation": "12 words max", "correction": "what is actually right in 10 words max, or empty", "sources": ["url"]}]. Return [] if nothing is worth checking.
        """
        Task {
            defer { checking = false }
            do {
                let text = try await Brain.run(prompt, cwd: selected?.folder, tools: tools + ["WebSearch"])
                let found = Brain.decode(text, as: [Fact].self) ?? []
                facts.insert(contentsOf: found, at: 0)
                if found.contains(where: { ["false", "misleading"].contains($0.verdict.lowercased()) }) {
                    alert = true
                    NSSound(named: "Tink")?.play()
                    try? await Task.sleep(for: .seconds(6))
                    alert = false
                }
            } catch { report(error) }
        }
    }

    private func report(_ error: Error) {
        let msg = error.localizedDescription
        if msg.lowercased().contains("auth") || msg.lowercased().contains("login") { signedIn = false }
        notice = msg
    }

    func refreshSignIn() async {
        signedIn = await Brain.isSignedIn()
        if signedIn, let n = notice, n.lowercased().contains("auth") || n.lowercased().contains("login") { notice = nil }
    }

    func signIn() {
        let script = "tell application \"Terminal\" to activate\ntell application \"Terminal\" to do script \"claude auth login\""
        NSAppleScript(source: script)?.executeAndReturnError(nil)
        // keep checking for up to 2 minutes so the banner clears on its own
        Task {
            for _ in 0..<40 where !signedIn {
                try? await Task.sleep(for: .seconds(3))
                await refreshSignIn()
            }
        }
    }

    // MARK: Retention: every meeting is saved as markdown

    func takeScreenshot() {
        guard let dir = meetingDir else { return }
        let tf = DateFormatter(); tf.dateFormat = "HH.mm.ss"
        let url = dir.appendingPathComponent("screenshots/\(tf.string(from: Date())).png")
        Task {
            do {
                try await ScreenGrab.screenshot(to: url)
                NSSound(named: "Pop")?.play()
                withAnimation(.snappy) { lines.append(Line(source: .screenshot, text: "Screenshot", image: url)) }
            } catch {
                notice = "Screenshot failed: \(error.localizedDescription). Allow Petalpal in System Settings → Privacy → Screen & System Audio Recording."
            }
        }
    }

    func toggleRecording() async {
        if let r = recorder {
            await r.stop()
            recorder = nil; recording = false
            notice = "Recording saved in your meeting folder."
            return
        }
        guard let dir = meetingDir else { return }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let r = MeetingRecorder()
            r.onFail = { [weak self] msg in Task { @MainActor in self?.recorder = nil; self?.recording = false; self?.notice = "Recording stopped: \(msg)" } }
            try await r.start(to: dir.appendingPathComponent("recording.mov"))
            recorder = r; recording = true
        } catch {
            notice = "Couldn't record: \(error.localizedDescription). Allow Petalpal in System Settings → Privacy → Screen & System Audio Recording."
        }
    }

    func openMeetingFolder() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Petalpal")
        NSWorkspace.shared.open(meetingDir.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? docs)
    }

    private func saveTranscript() {
        guard !lines.isEmpty, let dir = meetingDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tf = DateFormatter(); tf.dateFormat = "HH:mm:ss"
        var md = "# \(dir.lastPathComponent)\n\n"
        if FileManager.default.fileExists(atPath: dir.appendingPathComponent("recording.mov").path) { md += "🎥 [Recording](recording.mov)\n\n" }
        if !cards.isEmpty { md += "## Answers\n" + cards.reversed().filter { !$0.say.isEmpty }.map { "- **\($0.trigger)**: \($0.say)" }.joined(separator: "\n") + "\n\n" }
        if !facts.isEmpty { md += "## Fact checks\n" + facts.map { "- [\($0.verdict)] \($0.claim) — \($0.explanation)" }.joined(separator: "\n") + "\n\n" }
        md += "## Transcript\n" + lines.map { l in
            let t = "`\(tf.string(from: l.time))`"
            if let img = l.image { return "\(t) 📷\n\n![Screenshot](screenshots/\(img.lastPathComponent))" }
            return "\(t) **\(l.source.rawValue)**: \(l.text)"
        }.joined(separator: "\n\n") + "\n"
        try? md.write(to: dir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        notice = "Saved to Documents/Petalpal/\(dir.lastPathComponent)"
    }
}
