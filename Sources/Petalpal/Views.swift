import SwiftUI
import AppKit
import BotAvatarsKit

struct PanelView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow
    var floating = false
    @State private var question = ""
    @FocusState private var askFocused: Bool
    @AppStorage("avatar") private var avatar: BotAvatarType = .flower
    @AppStorage("voiceID") private var voiceID = ""
    @AppStorage("voicePitch") private var voicePitch = 1.25

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            actions
            if app.voice.state == .off {
            Picker("View", selection: $app.tab) {
                Text(app.cards.isEmpty ? "Answers" : "Answers \(app.cards.count)").tag(AppState.Tab.say)
                Text(app.facts.isEmpty ? "Facts" : "Facts \(app.facts.count)").tag(AppState.Tab.facts)
                Text("Transcript").tag(AppState.Tab.transcript)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            }
            if let n = app.notice { Banner(text: n, symbol: "info.circle", tint: .yellow) { app.notice = nil } }
            if !app.signedIn {
                Banner(text: "Claude is signed out, so answers are off.", symbol: "person.crop.circle.badge.exclamationmark", tint: .orange,
                       actionTitle: "Sign In", action: app.signIn)
            }
            Group {
                if app.showPicker { ProjectChooser().transition(.opacity) }
                else { VoiceSwitch(voice: app.voice) { content } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.snappy, value: app.showPicker)
            .animation(.snappy, value: app.tab)
            .animation(.snappy, value: app.cards.map(\.id))
            if app.voice.state == .off {
            HStack(spacing: 6) {
                TextField("Ask anything about this project…", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .focused($askFocused)
                    .onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up") }
                    .buttonStyle(.borderedProminent)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            }
        }
        .padding(12)
        .frame(width: 360, height: 540)
        .defaultFocus($askFocused, true)
        .onAppear { askFocused = true; Task { await app.refreshSignIn() } }
    }

    private func send() { app.ask(question); question = "" }

    private var header: some View {
        HStack(spacing: 10) {
            BotAvatar(type: avatar, state: app.mood == .thinking || app.mood == .alert ? .working : .default,
                      size: 64, color: app.mood == .alert ? BotColor("#ff453a") : nil)
                .frame(width: 76, height: 76)
                .simultaneousGesture(TapGesture().onEnded { withAnimation(.snappy) { app.liveAssist.toggle() } })
                .overlay(alignment: .bottom) {
                    if app.liveAssist {
                        Text("LIVE").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.green, in: .capsule)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .help(app.liveAssist ? "Live Assist is on. Click to turn it off." : "Click to turn on Live Assist: I answer every question as it's asked.")
            VStack(alignment: .leading, spacing: 3) {
                Menu {
                    Picker("Project", selection: Binding(get: { app.selectedID }, set: { app.select($0) })) {
                        Text("No project").tag(UUID?.none)
                        ForEach(app.projects) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Button("New Project…") { app.newProject(); openWindow.bringUp("projects") }
                    Button("Edit Projects…") { openWindow.bringUp("projects") }
                } label: {
                    Text(app.selected?.name ?? "Choose project").font(.headline)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(app.isListening)
                StatusLine()
                if app.isListening {
                    HStack(spacing: 10) {
                        LevelMeter(label: "Call", level: app.callAudioOn ? app.callLevel : 0)
                        LevelMeter(label: "Mic", level: app.micLevel)
                    }
                }
            }
            Spacer(minLength: 0)
            Button(action: app.startTapped) {
                Label(app.isListening ? "Stop" : "Start", systemImage: app.isListening ? "stop.fill" : "mic.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(app.isListening ? .red : .accentColor)
            .controlSize(.large)
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button("Catch Up", systemImage: "arrow.counterclockwise", action: app.catchUp)
                .keyboardShortcut("k", modifiers: .command)
                .help("Summarize the last few minutes (⌘K)")
                .disabled(app.lines.isEmpty)
            Button("Answer", systemImage: "text.bubble") { app.suggest(force: true) }
                .keyboardShortcut(.return, modifiers: .command)
                .help("What should I say right now? (⌘↩)")
                .disabled(app.lines.isEmpty)
            Spacer()
            if !app.isListening { TalkButton(voice: app.voice) }
            if app.isListening {
            Button { app.takeScreenshot() } label: { Image(systemName: "camera") }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .help("Screenshot the meeting, pinned to the transcript (⇧⌘S)")
                .disabled(!app.isListening)
            Button { Task { await app.toggleRecording() } } label: {
                Image(systemName: app.recording ? "stop.circle.fill" : "record.circle")
                    .foregroundStyle(app.recording ? Color.red : Color.primary)
                    .symbolEffect(.pulse, isActive: app.recording)
            }
                .help(app.recording ? "Stop recording" : "Record the whole meeting: screen, call audio and your mic")
            }
            Menu {
                Toggle("Live Assist", isOn: $app.liveAssist)
                Toggle("Read Answers Aloud (Use Headphones)", isOn: $app.speakAnswers)
                Menu("Voice") {
                    Picker("Voice", selection: Binding(get: { _ = voiceID; return VoiceSettings.selectedID },
                                                       set: { voiceID = $0; app.voice.preview() })) {
                        if Kokoro.installed {
                            ForEach(Kokoro.voices, id: \.id) { Text("\($0.name) · Kokoro").tag("kokoro:\($0.id)") }
                            Divider()
                        }
                        ForEach(VoiceSettings.choices, id: \.identifier) { Text(VoiceSettings.label($0)).tag($0.identifier) }
                        Divider()
                        ForEach(VoiceSettings.fun, id: \.identifier) { Text(VoiceSettings.label($0)).tag($0.identifier) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Picker("Style", selection: Binding(get: { voicePitch }, set: { voicePitch = $0; app.voice.preview() })) {
                        ForEach(VoiceSettings.pitches, id: \.value) { Text($0.name).tag($0.value) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    if !Kokoro.installed {
                        Button(app.kokoroInstalling ? "Setting Up Kokoro…" : "Set Up Kokoro Voices (Free, ~200 MB)…", action: app.installKokoro)
                            .disabled(app.kokoroInstalling)
                    }
                    Button("Download Apple Premium Voices…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension")!)
                    }
                }
                Divider()
                Button("Projects…") { openWindow.bringUp("projects") }
                Picker("Avatar", selection: $avatar) {
                    ForEach(BotAvatarType.allCases) { Text($0.rawValue.capitalized).tag($0) }
                }
                if !floating { Button("Keep on Top") { openWindow.bringUp("float") } }
                Button("Open Meeting Folder", action: app.openMeetingFolder)
                Button("Clear Answers", action: app.clearCards).disabled(app.cards.isEmpty)
                Divider()
                Button("Quit Petalpal") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    @ViewBuilder private var content: some View {
        switch app.tab {
        case .say: AnswersList()
        case .facts: FactsList()
        case .transcript: TranscriptList()
        }
    }
}

// MARK: - Header pieces

struct StatusLine: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label(ctx.date)).monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
    private var color: Color {
        switch app.mood {
        case .alert: return .orange
        case .thinking: return .purple
        case .listening: return app.liveAssist ? .green : .red
        default: return app.liveAssist ? .green : .secondary
        }
    }
    private func label(_ now: Date) -> String {
        switch app.mood {
        case .alert: return "Check that claim"
        case .thinking: return "Thinking…"
        case .listening:
            let s = Int(now.timeIntervalSince(app.startedAt ?? now))
            return String(format: app.liveAssist ? "Live Assist %d:%02d" : "Listening %d:%02d", s / 60, s % 60)
        default: return app.liveAssist ? "Live Assist on" : "Idle"
        }
    }
    // (recording shows as a pulsing red button in the toolbar)
}

struct LevelMeter: View {
    let label: String; let level: Float
    var body: some View {
        HStack(spacing: 4) {
            Text(label).font(.caption2).foregroundStyle(.secondary).fixedSize()
            ProgressView(value: Double(min(1, level * 20)))
                .progressViewStyle(.linear)
                .controlSize(.mini)
                .frame(width: 36)
        }
    }
}

struct Banner: View {
    let text: String; let symbol: String; let tint: Color
    var actionTitle = "Dismiss"
    let action: () -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button(actionTitle, action: action).buttonStyle(.link)
        }
        .font(.caption)
        .padding(8)
        .background(tint.opacity(0.1), in: .rect(cornerRadius: 6))
    }
}

// MARK: - Lists

private struct Row<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 5) { content }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quinary, in: .rect(cornerRadius: 8))
    }
}

struct AnswersList: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        if app.cards.isEmpty {
            ContentUnavailableView("Ask me anything", systemImage: "text.bubble",
                                   description: Text(app.isListening ? "When someone asks you something, a reply you can say appears here." : "Type a question below, or press Start when your call begins."))
                .transition(.opacity)
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(app.cards) { AnswerRow(card: $0, prominent: app.liveAssist && $0.id == app.cards.first?.id).transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity)) }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct AnswerRow: View {
    let card: AppState.Card
    var prominent = false
    @State private var copied = false
    private var title: (String, String) {
        switch card.kind {
        case "catchup": return ("Catch-up", "arrow.counterclockwise")
        case "ask": return ("You asked", "questionmark.bubble")
        default: return ("Say this", "quote.bubble")
        }
    }
    var body: some View {
        Row {
            HStack(spacing: 4) {
                Label(title.0, systemImage: title.1).font(.caption.weight(.semibold))
                if card.kind == "answer" && !card.trigger.isEmpty {
                    Text("· \(card.trigger)").font(.caption).lineLimit(1)
                }
                Spacer()
                if !card.pending && card.error == nil && !card.say.isEmpty {
                    Text(card.time, style: .time).font(.caption2)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(([card.say] + card.points.map { "- " + $0 }).joined(separator: "\n"), forType: .string)
                        withAnimation(.snappy) { copied = true }
                    } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace)) }
                        .buttonStyle(.borderless)
                        .help("Copy")
                }
            }
            .foregroundStyle(.secondary)
            if card.kind == "ask" {
                Text(card.trigger).font(.callout.weight(.semibold)).textSelection(.enabled)
            }
            if let e = card.error {
                Label(e, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            } else if card.say.isEmpty {
                ThinkingLine(since: card.time)
            } else {
                Text(card.say).font(prominent ? .title3.weight(.medium) : .body).textSelection(.enabled)
                ForEach(Array(card.points.enumerated()), id: \.offset) { _, p in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("•")
                        Text(p).textSelection(.enabled)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if card.pending && !card.say.isEmpty { ProgressView().controlSize(.mini).padding(8) }
        }
    }
}

/// "Thinking… 4s" while Claude starts up and reads the project.
struct ThinkingLine: View {
    let since: Date
    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Thinking… \(max(0, Int(ctx.date.timeIntervalSince(since))))s").monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }
}

struct FactsList: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        if app.facts.isEmpty {
            ContentUnavailableView("No claims checked yet", systemImage: "checkmark.seal",
                                   description: Text("Every 20 seconds, numbers, dates and claims are checked against the web and your project."))
        } else {
            ScrollView {
                LazyVStack(spacing: 8) { ForEach(app.facts) { FactRow(fact: $0) } }
            }
        }
    }
}

struct FactRow: View {
    let fact: AppState.Fact
    private var style: (Color, String) {
        switch fact.verdict.lowercased() {
        case "true": return (.green, "checkmark.circle.fill")
        case "false": return (.red, "xmark.circle.fill")
        case "misleading": return (.orange, "exclamationmark.triangle.fill")
        default: return (.secondary, "questionmark.circle.fill")
        }
    }
    var body: some View {
        Row {
            HStack(spacing: 4) {
                Image(systemName: style.1).foregroundStyle(style.0)
                Text(fact.verdict.capitalized).font(.caption.weight(.semibold))
                Spacer()
                if let s = fact.speaker { Text(s).font(.caption2.monospaced()).foregroundStyle(.secondary) }
            }
            Text(fact.claim).font(.callout.weight(.medium))
            Text(fact.explanation).font(.callout).foregroundStyle(.secondary)
            if let c = fact.correction, !c.isEmpty {
                Text(c).font(.callout).foregroundStyle(style.0)
            }
            HStack(spacing: 10) {
                ForEach((fact.sources ?? []).prefix(3), id: \.self) { s in
                    if let u = URL(string: s) { Link(u.host() ?? s, destination: u).font(.caption) }
                }
            }
        }
    }
}

struct TranscriptList: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        if app.lines.isEmpty && app.partial.isEmpty {
            ContentUnavailableView("No transcript", systemImage: "waveform",
                                   description: Text("The live transcript appears here and is saved with your screenshots in Documents/Petalpal when you stop."))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(app.lines) { TranscriptLine(source: $0.source, text: $0.text, live: false, image: $0.image) }
                        ForEach(Array(app.partial.keys), id: \.self) { TranscriptLine(source: $0, text: app.partial[$0] ?? "", live: true) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .textSelection(.enabled)
                }
                .onChange(of: app.lines.count) { proxy.scrollTo("end") }
                .onChange(of: app.partial) { proxy.scrollTo("end") }
            }
        }
    }
}

struct TranscriptLine: View {
    let source: AppState.Source; let text: String; let live: Bool
    var image: URL? = nil
    var body: some View {
        HStack(alignment: image == nil ? .firstTextBaseline : .top, spacing: 8) {
            Text(source.rawValue)
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(source == .call ? Color.purple : source == .mic ? Color.blue : Color.orange)
                .frame(width: 32, alignment: .leading)
            if let image {
                AsyncImage(url: image) { img in img.resizable().scaledToFit() } placeholder: { ProgressView().controlSize(.small) }
                    .frame(maxHeight: 130)
                    .clipShape(.rect(cornerRadius: 6))
                    .onTapGesture { NSWorkspace.shared.open(image) }
                    .help("Open screenshot")
            } else {
                Text(text).font(.callout).foregroundStyle(live ? .secondary : .primary)
            }
        }
    }
}

// MARK: - "Which project?" step on Start

struct ProjectChooser: View {
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Which project is this call about?").font(.headline)
            List {
                row("New project…", detail: "Add a folder and notes", symbol: "plus", selected: false) {
                    app.showPicker = false; app.newProject(); openWindow.bringUp("projects")
                }
                ForEach(app.projects) { p in
                    row(p.name, detail: p.folder.isEmpty ? "Notes only" : (p.folder as NSString).abbreviatingWithTildeInPath,
                        symbol: "folder", selected: p.id == app.selectedID) { app.begin(with: p) }
                }
                row("General meeting", detail: "No project context", symbol: "person.2", selected: false) { app.begin(with: nil) }
                if !app.suggestions.isEmpty {
                    Section("Found on this Mac") {
                        ForEach(app.suggestions.prefix(10), id: \.self) { path in
                            row((path as NSString).lastPathComponent, detail: (path as NSString).abbreviatingWithTildeInPath,
                                symbol: "folder.badge.plus", selected: false) { app.begin(with: app.addFound(path)) }
                        }
                    }
                }
            }
            .listStyle(.bordered)
            HStack {
                Button("Edit Projects…") { openWindow.bringUp("projects") }
                Spacer()
                Button("Cancel") { app.showPicker = false }.keyboardShortcut(.cancelAction)
            }
            .controlSize(.small)
        }
    }

    private func row(_ title: String, detail: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }
}

// MARK: - Projects editor window

struct ProjectsEditor: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $app.editingID) {
                    Section("My Projects") {
                        ForEach(app.projects) { p in
                            Label(p.name, systemImage: "folder").tag(p.id)
                                .contextMenu { Button("Remove", role: .destructive) { app.removeProject(p.id) } }
                        }
                    }
                    Section {
                        if app.scanning {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Scanning…").foregroundStyle(.secondary) }
                        } else if app.suggestions.isEmpty {
                            Text("Nothing new found").foregroundStyle(.secondary)
                        }
                        ForEach(app.suggestions, id: \.self) { path in
                            HStack {
                                Label((path as NSString).lastPathComponent, systemImage: "folder.badge.plus")
                                    .foregroundStyle(.secondary)
                                    .help((path as NSString).abbreviatingWithTildeInPath)
                                Spacer()
                                Button { app.addFound(path) } label: { Image(systemName: "plus.circle.fill") }
                                    .buttonStyle(.borderless)
                                    .help("Add project")
                            }
                        }
                    } header: {
                        HStack {
                            Text("Found in \((app.scanRoot as NSString).abbreviatingWithTildeInPath)").lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Menu {
                                Button("Change Root Folder…") {
                                    let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
                                    panel.directoryURL = URL(fileURLWithPath: app.scanRoot)
                                    if panel.runModal() == .OK, let u = panel.url { app.scanRoot = u.path }
                                }
                                Button("Rescan") { app.scanProjects() }
                                if !app.suggestions.isEmpty {
                                    Button("Add All \(app.suggestions.count)") { app.suggestions.forEach { app.addFound($0) } }
                                }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                }
                Divider()
                HStack(spacing: 0) {
                    Button { app.newProject() } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                        .help("New empty project")
                    Button { if let id = app.editingID { app.removeProject(id) } } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                        .disabled(app.editingID == nil)
                        .help("Remove project")
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(4)
            }
            .frame(width: 240)
            Divider()
            if let i = app.projects.firstIndex(where: { $0.id == app.editingID }) {
                Form {
                    TextField("Name", text: $app.projects[i].name)
                    LabeledContent("Folder") {
                        HStack {
                            Text(app.projects[i].folder.isEmpty ? "None" : (app.projects[i].folder as NSString).abbreviatingWithTildeInPath)
                                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Button("Choose…") {
                                let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
                                if panel.runModal() == .OK, let u = panel.url { app.projects[i].folder = u.path }
                            }
                        }
                    }
                    Section("Notes") {
                        TextEditor(text: $app.projects[i].note).frame(minHeight: 200)
                    }
                    Text("Notes and the folder's README/docs are sent with each request. Claude can also search the folder.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            } else {
                ContentUnavailableView {
                    Label(app.projects.isEmpty ? "No projects yet" : "No project selected", systemImage: "folder.badge.plus")
                } description: {
                    Text("Add a project, choose its folder, and add notes such as people, goals and key numbers.")
                } actions: {
                    Button("Add Project") { app.newProject() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(width: 700, height: 460)
        .onAppear { if app.editingID == nil { app.editingID = app.projects.first?.id }; app.scanProjects() }
    }
}

extension OpenWindowAction {
    /// Menu bar apps don't come to the front on their own, so force the window up.
    @MainActor func bringUp(_ id: String) {
        callAsFunction(id: id)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.windows.first { $0.identifier?.rawValue.contains(id) == true }?.makeKeyAndOrderFront(nil)
        }
    }
}

// MARK: - Talk mode

struct TalkButton: View {
    @ObservedObject var voice: VoiceChat
    var body: some View {
        Button(voice.state == .off ? "Talk" : "End", systemImage: voice.state == .off ? "waveform" : "xmark", action: voice.toggle)
            .keyboardShortcut("t", modifiers: .command)
            .help(voice.state == .off ? "Talk to Petal out loud (⌘T)" : "End the conversation (⌘T)")
    }
}

/// Shows the voice screen while talking, the normal tabs otherwise.
struct VoiceSwitch<Normal: View>: View {
    @ObservedObject var voice: VoiceChat
    @ViewBuilder var normal: Normal
    var body: some View {
        Group {
            if voice.state == .off { normal } else { TalkView(voice: voice).transition(.opacity.combined(with: .scale(scale: 0.97))) }
        }
        .animation(.snappy, value: voice.state == .off)
    }
}

struct TalkView: View {
    @ObservedObject var voice: VoiceChat
    @AppStorage("avatar") private var avatar: BotAvatarType = .flower

    private var status: String {
        switch voice.state {
        case .starting: return "Waking up…"
        case .listening: return voice.heard.isEmpty ? "I'm listening…" : "Listening…"
        case .thinking: return "Thinking…"
        case .speaking: return "Speaking…"
        case .off: return ""
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            BotAvatar(type: avatar, state: voice.state == .thinking ? .working : .default, size: 120)
                .frame(width: 150, height: 150)
                .scaleEffect(voice.state == .listening ? 1 + CGFloat(min(voice.level * 3, 0.14)) : voice.state == .speaking ? 1.05 : 1)
                .animation(.spring(duration: 0.25), value: voice.level)
                .animation(.spring(duration: 0.4), value: voice.state)
            Text(status).font(.headline).contentTransition(.opacity)
            Group {
                if voice.state == .speaking || (voice.state == .thinking && !voice.reply.isEmpty) {
                    Text(voice.reply).font(.title3)
                } else if !voice.heard.isEmpty {
                    Text("“\(voice.heard)”").font(.callout).italic().foregroundStyle(.secondary)
                } else {
                    Text("Just talk. I'll answer out loud.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .lineLimit(5)
            .padding(.horizontal, 8)
            .animation(.snappy, value: voice.reply)
            Spacer(minLength: 0)
            Button("End Conversation", systemImage: "xmark", action: voice.stop)
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
    }
}
