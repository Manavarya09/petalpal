import Foundation

/// Talks to Claude through the locally installed, signed-in Claude Code CLI (`claude -p`).
/// No API key: it uses your Claude account.
enum Brain {
    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    static let claudePath: String? = {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    static let persona = """
    You are Petalpal, a sharp, friendly meeting copilot that lives on the user's Mac. \
    You hear a live transcript of a call and whisper help to the user. Sources: \
    CALL = audio playing on the laptop (remote participants). MIC = the user's microphone \
    (the user, plus anyone in the room or on a phone speaker nearby). Transcripts are \
    machine-generated, so fix obvious mishearings. Be fast and concrete. \
    Never invent project facts: if the context doesn't say, say so. Reply with ONLY the JSON asked for.
    """

    /// Runs one headless Claude turn and returns its final text.
    static func run(_ prompt: String, cwd: String?, tools: [String], model: String = "sonnet", timeout: TimeInterval = 120) async throws -> String {
        guard let claude = claudePath else { throw Failure(message: "Claude CLI not found. Install Claude Code, then run `claude auth login`.") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: claude)
        p.arguments = ["-p", "--output-format", "json", "--model", model,
                       "--system-prompt", persona,
                       "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands",
                       "--no-session-persistence", "--no-chrome",
                       "--tools", tools.joined(separator: ","),
                       "--allowedTools", tools.joined(separator: ",")]
        let dir = cwd.flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath } ?? NSHomeDirectory()
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        p.environment = env
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input; p.standardOutput = output; p.standardError = errors

        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global().async {
                do { try p.run() } catch { cont.resume(throwing: error); return }
                input.fileHandleForWriting.write(Data(prompt.utf8))
                try? input.fileHandleForWriting.close()
                let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                let out = output.fileHandleForReading.readDataToEndOfFile()
                let err = errors.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                killer.cancel()
                struct R: Decodable { let result: String?; let is_error: Bool? }
                if let r = try? JSONDecoder().decode(R.self, from: out), let text = r.result {
                    if r.is_error == true { cont.resume(throwing: Failure(message: text)) } else { cont.resume(returning: text) }
                } else {
                    let msg = String(data: err.isEmpty ? out : err, encoding: .utf8) ?? "unknown error"
                    cont.resume(throwing: Failure(message: p.terminationReason == .uncaughtSignal ? "Claude timed out" : String(msg.prefix(300))))
                }
            }
        }
    }

    /// Pulls the first JSON object/array out of a model reply and decodes it.
    static func decode<T: Decodable>(_ text: String, as: T.Type) -> T? {
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }),
              let end = text.lastIndex(where: { $0 == "}" || $0 == "]" }), start < end else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(text[start...end].utf8))
    }

    static func isSignedIn() async -> Bool {
        guard let claude = claudePath else { return false }
        return await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let p = Process(); let out = Pipe()
                p.executableURL = URL(fileURLWithPath: claude); p.arguments = ["auth", "status"]; p.standardOutput = out
                p.standardError = Pipe()
                guard (try? p.run()) != nil else { cont.resume(returning: false); return }
                let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
                struct S: Decodable { let loggedIn: Bool }
                cont.resume(returning: (try? JSONDecoder().decode(S.self, from: d))?.loggedIn ?? false)
            }
        }
    }
}
