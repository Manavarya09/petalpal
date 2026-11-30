import SwiftUI
import AVFoundation

enum Mood: Equatable { case idle, listening, thinking, alert }

@MainActor
final class AppState: ObservableObject {
    enum Source: String { case call = "CALL", mic = "MIC" }
    enum Tab: String, CaseIterable { case say = "Say this", facts = "Fact check", transcript = "Transcript" }

    struct Line: Identifiable { let id = UUID(); let source: Source; let text: String; let time = Date() }
    struct Card: Identifiable {
        let id = UUID(); var kind: String; var trigger: String; var say: String; var points: [String]; var confidence: String; let time = Date()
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

    var mood: Mood {
        if alert { return .alert }
        if thinking > 0 { return .thinking }
        if isListening { return .listening }
        return .idle
    }
    var menuIcon: String { alert ? "exclamationmark.bubble.fill" : isListening ? "camera.macro.circle.fill" : "camera.macro" }

    private var context = ""
    private var mic: MicCapture?, system: SystemAudioCapture?
    private var micT: LiveTranscriber?, callT: LiveTranscriber?
    private var suggesting = false, suggestAgain = false, lastSuggest = Date.distantPast, wordsSinceSuggest = 0
    private var unchecked: [Line] = [], checking = false
    private var factTimer: Timer?

    init() { Task { signedIn = await Brain.isSignedIn() } }

    // MARK: Session

    func startTapped() { if isListening { Task { await stop() } } else { showPicker = true; scanProjects() } }

    func begin(with project: Project?) {
        showPicker = false
        selectedID = project?.id
        UserDefaults.standard.set(project?.id.uuidString, forKey: "selected")
        lines = []; cards = []; facts = []; partial = [:]; unchecked = []; notice = nil
        isListening = true; startedAt = Date()
        Task {
            signedIn = await Brain.isSignedIn()
            context = await Task.detached { project.map(ContextBuilder.build) ?? "PROJECT: none (general meeting)" }.value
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
        if Self.isQuestion(t) || (wordsSinceSuggest > 70 && Date().timeIntervalSince(lastSuggest) > 40) { suggest() }
    }

    static func isQuestion(_ s: String) -> Bool {
        let l = s.lowercased()
        if l.contains("?") { return true }
        let starts = ["what", "how", "why", "when", "where", "who", "which", "can you", "could you", "do you", "does", "did", "are you", "is it", "is there", "will you", "would you", "should we", "any update", "thoughts", "tell me", "walk me", "explain"]
        return starts.contains { l.hasPrefix($0) }
    }

    func transcriptText(maxChars: Int = 4000) -> String {
        let all = lines.map { "[\($0.source.rawValue)] \($0.text)" }.joined(separator: "\n")
        let live = partial.map { "[\($0.key.rawValue), still speaking] \($0.value)" }.joined(separator: "\n")
        return String((all + "\n" + live).suffix(maxChars))
    }

    private var tools: [String] { (selected?.folder.isEmpty ?? true) ? [] : ["Read", "Grep", "Glob"] }

    // MARK: Claude

    /// Writes "what should I say" for the latest exchange (auto or manual).
    func suggest(force: Bool = false) {
        if suggesting { suggestAgain = true; return }
        guard force || !lines.isEmpty else { return }
        suggesting = true; lastSuggest = Date(); wordsSinceSuggest = 0
        let prompt = """
        <project_context>
        \(context)
        </project_context>
        <transcript>
        \(transcriptText())
        </transcript>
        Look at the latest lines. If someone asked the user something, or the user is expected to respond or contribute, \
        write what the user should say. \(force ? "The user explicitly asked for help now, so always give your best answer." : "")
        Return JSON: {"trigger": "short paraphrase of what was asked", "say": "1-3 natural first-person sentences the user can say out loud", \
        "points": ["up to 3 short supporting facts from the project"], "confidence": "high|medium|low"}. \
        If nothing needs a reply, return {"say": ""}. Only open project files if the answer needs a detail missing above.
        """
        runCard(kind: "answer", prompt: prompt, tools: tools) { [weak self] in
            guard let self else { return }
            self.suggesting = false
            if self.suggestAgain { self.suggestAgain = false; self.suggest() }
        }
    }

    func catchUp() {
        let prompt = """
        <project_context>
        \(String(context.prefix(6000)))
        </project_context>
        <transcript>
        \(transcriptText(maxChars: 9000))
        </transcript>
        The user zoned out. Catch them up on the last few minutes. Return JSON: {"trigger": "Catch-up", \
        "say": "2-3 sentence summary of what's being discussed right now", "points": ["key facts, decisions, numbers, or anything asked of the user, max 5"], "confidence": "high"}
        """
        runCard(kind: "catchup", prompt: prompt, tools: [])
    }

    func ask(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        let prompt = """
        <project_context>
        \(context.isEmpty ? (selected.map(ContextBuilder.build) ?? "") : context)
        </project_context>
        <transcript>
        \(transcriptText())
        </transcript>
        The user typed this question to you: \(q)
        Answer using the project, the transcript, and the web if needed. Return JSON: {"trigger": "\(q.replacingOccurrences(of: "\"", with: "'"))", \
        "say": "the direct answer, 1-3 sentences", "points": ["supporting details or sources, max 4"], "confidence": "high|medium|low"}
        """
        runCard(kind: "ask", prompt: prompt, tools: tools + ["WebSearch"])
    }

    private func runCard(kind: String, prompt: String, tools: [String], done: (() -> Void)? = nil) {
        thinking += 1
        tab = .say
        Task {
            defer { thinking -= 1; done?() }
            do {
                let text = try await Brain.run(prompt, cwd: selected?.folder, tools: tools)
                struct R: Decodable { let trigger: String?; let say: String?; let points: [String]?; let confidence: String? }
                guard let r = Brain.decode(text, as: R.self) else { cards.insert(Card(kind: kind, trigger: "", say: text, points: [], confidence: "low"), at: 0); return }
                guard let say = r.say, !say.isEmpty else { return }
                cards.insert(Card(kind: kind, trigger: r.trigger ?? "", say: say, points: r.points ?? [], confidence: r.confidence ?? "medium"), at: 0)
            } catch {
                report(error)
            }
        }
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
        "explanation": "one sentence", "correction": "what is actually right, or empty", "sources": ["url"]}]. Return [] if nothing is worth checking.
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

    private func saveTranscript() {
        guard !lines.isEmpty else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Petalpal")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH.mm"
        let tf = DateFormatter(); tf.dateFormat = "HH:mm:ss"
        let name = "\(df.string(from: startedAt ?? Date())) \(selected?.name ?? "Meeting").md"
        var md = "# \(selected?.name ?? "Meeting") — \(df.string(from: startedAt ?? Date()))\n\n"
        if !cards.isEmpty { md += "## Suggestions\n" + cards.reversed().map { "- **\($0.trigger)**: \($0.say)" }.joined(separator: "\n") + "\n\n" }
        if !facts.isEmpty { md += "## Fact checks\n" + facts.map { "- [\($0.verdict)] \($0.claim) — \($0.explanation)" }.joined(separator: "\n") + "\n\n" }
        md += "## Transcript\n" + lines.map { "`\(tf.string(from: $0.time))` **\($0.source.rawValue)**: \($0.text)" }.joined(separator: "\n\n") + "\n"
        try? md.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        notice = "Saved transcript to Documents/Petalpal/\(name)"
    }
}
