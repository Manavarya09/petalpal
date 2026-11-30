import SwiftUI
import AppKit
import BotAvatarsKit

@main
struct PetalpalApp: App {
    @StateObject private var app = AppState()

    init() {
        // `Petalpal --snapshot <dir>` renders the README images, then exits.
        // `Petalpal --voices` lists the voices this app can use, then exits.
        if CommandLine.arguments.contains("--voices") {
            for v in VoiceSettings.choices + VoiceSettings.fun { print(VoiceSettings.label(v), "·", v.identifier) }
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            Snapshot.render(to: CommandLine.arguments[i + 1])
            exit(0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(app)
        } label: {
            Image(nsImage: MenuIcon.image(listening: app.isListening, alert: app.alert))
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

/// The menu bar icon: the same chubby five-petal flower as the avatar, with two eyes.
enum MenuIcon {
    static func image(listening: Bool, alert: Bool, size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let u = size / 18, c = CGPoint(x: 9 * u, y: 9 * u)
            let flower = NSBezierPath()
            for k in 0..<5 {
                let a = CGFloat(k) * 2 * .pi / 5 + .pi / 2, r = 4.3 * u, d = 4.1 * u
                flower.append(NSBezierPath(ovalIn: NSRect(x: c.x + cos(a) * d - r, y: c.y + sin(a) * d - r, width: r * 2, height: r * 2)))
            }
            flower.append(NSBezierPath(ovalIn: NSRect(x: c.x - 5.2 * u, y: c.y - 5.2 * u, width: 10.4 * u, height: 10.4 * u)))
            let base = alert ? NSColor(srgbRed: 1, green: 0.33, blue: 0.33, alpha: 1) : NSColor(srgbRed: 0.91, green: 0.36, blue: 0.6, alpha: 1)
            NSGradient(starting: base.blended(withFraction: 0.35, of: .white)!, ending: base)!.draw(in: flower, angle: -60)
            NSColor(srgbRed: 0.16, green: 0.12, blue: 0.26, alpha: 1).setFill()
            for x in [6.1, 10.1] { NSBezierPath(ovalIn: NSRect(x: x * u, y: 7.6 * u, width: 1.9 * u, height: 2.9 * u)).fill() }
            if listening {
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: NSRect(x: 13 * u, y: 0.4 * u, width: 4.6 * u, height: 4.6 * u)).fill()
            }
            return true
        }
        img.isTemplate = false
        return img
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

        save(HStack(spacing: 20) {
            Image(nsImage: MenuIcon.image(listening: false, alert: false, size: 72))
            Image(nsImage: MenuIcon.image(listening: true, alert: false, size: 72))
            Image(nsImage: MenuIcon.image(listening: true, alert: true, size: 72))
        }.padding(10), CGSize(width: 276, height: 92), "menu-icon.png")
        save(BotAvatar(type: .flower, size: 220).frame(width: 260, height: 260), CGSize(width: 260, height: 260), "flower.png")

        let slide = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("petalpal-demo-slide.png")
        let slideView = VStack(alignment: .leading, spacing: 14) {
            Text("Invoice exports · Q4").font(.system(size: 34, weight: .bold))
            HStack(alignment: .bottom, spacing: 18) {
                ForEach([0.5, 0.8, 0.65, 1.0], id: \.self) { h in RoundedRectangle(cornerRadius: 6).fill(.pink.gradient).frame(width: 70, height: 160 * h) }
            }
            Text("CSV ✓   PDF → Thursday").font(.system(size: 22, weight: .medium)).foregroundStyle(.secondary)
        }.padding(40).frame(width: 640, height: 360, alignment: .leading).background(Color(white: 0.12)).foregroundStyle(.white)
        if let img = ImageRenderer(content: slideView).nsImage, let tiff = img.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { try? png.write(to: slide) }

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
            .init(source: .screenshot, text: "Screenshot", image: slide),
            .init(source: .call, text: "And when can the PDF export go live?"),
        ]
        state.partial = [.mic: "I think we can do it by"]
        state.cards = [
            .init(kind: "answer", trigger: "When can the PDF export go live?",
                  say: "Thursday. The renderer's done, we're just waiting on the rounding fix.",
                  points: ["Renderer merged in #412", "Rounding fix in review"]),
            .init(kind: "catchup", trigger: "Catch-up", say: "Invoice exports: CSV is done, they want a PDF date.",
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
        state.liveAssist = true
        state.tab = .say; save(panel(), size, "panel-answers.png")
        state.liveAssist = false
        state.tab = .facts; save(panel(), size, "panel-facts.png")
        state.tab = .transcript; save(panel(), size, "panel-transcript.png")
        state.alert = true; state.tab = .facts; save(panel(), size, "panel-alert.png")
        state.alert = false; state.isListening = false
        state.voice.state = .speaking
        state.voice.reply = "Thursday, most likely. The renderer's merged, so it's just the rounding fix left."
        save(panel(), size, "panel-talk.png")
    }
}
