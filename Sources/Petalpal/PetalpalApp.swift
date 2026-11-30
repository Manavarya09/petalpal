import SwiftUI
import AppKit
import BotAvatarsKit

@main
struct PetalpalApp: App {
    @StateObject private var app = AppState()

    init() {
        // `Petalpal --snapshot <dir>` renders the README images, then exits.
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            Snapshot.render(to: CommandLine.arguments[i + 1])
            exit(0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(app)
        } label: {
            Image(systemName: app.menuIcon)
        }
        .menuBarExtraStyle(.window)

        Window("Petalpal", id: "float") {
            PanelView(floating: true).environmentObject(app)
        }
        .windowLevel(.floating)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.topTrailing)
        .defaultLaunchBehavior(.suppressed)

        Window("Petalpal Projects", id: "projects") {
            ProjectsEditor().environmentObject(app)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

/// `Petalpal --snapshot dir` renders the README images (demo data, nothing real) into `dir`.
enum Snapshot {
    @MainActor static func render(to dir: String) {
        _ = NSApplication.shared
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func save(_ view: some View, _ size: CGSize, _ name: String, wait: TimeInterval = 1.2) {
            let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            win.appearance = NSAppearance(named: .darkAqua)
            let host = NSHostingView(rootView: view)
            win.contentView = host
            win.orderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
            win.orderOut(nil)
        }

        save(BotAvatar(type: .flower, size: 220).frame(width: 260, height: 260), CGSize(width: 260, height: 260), "flower.png")

        let state = AppState()
        state.persist = false
        state.signedIn = true
        state.notice = nil
        let demo = Project(name: "Atlas Billing", folder: "~/code/atlas", note: "")
        state.projects = [demo]
        state.selectedID = demo.id
        state.isListening = true
        state.startedAt = Date().addingTimeInterval(-754)
        state.lines = [
            .init(source: .call, text: "Okay, so where are we on the invoice export?"),
            .init(source: .mic, text: "We shipped the CSV part last week. The worker still runs on Python 3.8, which is still getting security fixes."),
            .init(source: .call, text: "Nice. Stripe charges 2.9% plus 30 cents per card payment in the US, right?"),
            .init(source: .call, text: "And when can the PDF export go live?"),
        ]
        state.partial = [.mic: "I think we can do it by"]
        state.cards = [
            .init(kind: "ask", trigger: "What's blocking the PDF export?", pending: true),
            .init(kind: "answer", trigger: "When can the PDF export go live?",
                  say: "PDF export is next. The renderer is done, so realistically Thursday, after the totals rounding fix lands.",
                  points: ["Renderer merged in #412", "Rounding bug tracked in #419", "CSV export shipped Nov 21"]),
            .init(kind: "catchup", trigger: "Catch-up", say: "You're reviewing invoice exports. CSV is done; they're asking about PDF timing and Stripe fees.",
                  points: ["Asked of you: a PDF go-live date"]),
        ]
        state.facts = [
            .init(claim: "Python 3.8 is still getting security fixes", speaker: "MIC", verdict: "false",
                  explanation: "Python 3.8 reached end of life in October 2024.", correction: "Use Python 3.10 or newer.", sources: ["https://devguide.python.org/versions/"]),
            .init(claim: "Stripe charges 2.9% + 30¢ per US card payment", speaker: "CALL", verdict: "true",
                  explanation: "That's Stripe's standard US online card rate.", correction: "", sources: ["https://stripe.com/pricing"]),
        ]
        let panel = { PanelView(floating: true).environmentObject(state).background(Color(nsColor: .windowBackgroundColor)) }
        let size = CGSize(width: 360, height: 540)
        state.tab = .say; save(panel(), size, "panel-answers.png")
        state.tab = .facts; save(panel(), size, "panel-facts.png")
        state.tab = .transcript; save(panel(), size, "panel-transcript.png")
        state.alert = true; state.tab = .facts; save(panel(), size, "panel-alert.png")
    }
}
