import Testing
import Foundation
import AVFoundation
@testable import Petalpal

@MainActor @Test func parsesSayAndPoints() {
    let (say, points) = AppState.parse("""
    We can ship **Thursday**.
    The renderer is done.
    - Renderer merged in #412
    - Rounding fix
      still in review
    """)
    #expect(say == "We can ship Thursday. The renderer is done.")
    #expect(points == ["Renderer merged in #412", "Rounding fix still in review"])
}

@MainActor @Test func detectsQuestions() {
    #expect(AppState.isQuestion("When can it go live?"))
    #expect(AppState.isQuestion("any update on billing"))
    #expect(!AppState.isQuestion("We shipped it last week."))
}

@Test func scannerSkipsWorktreesAndFindsRepos() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("petalpal-scan-\(UUID())")
    let fm = FileManager.default
    try fm.createDirectory(at: root.appendingPathComponent("app/.git"), withIntermediateDirectories: true)
    try fm.createDirectory(at: root.appendingPathComponent("code/site"), withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: root.appendingPathComponent("code/site/package.json"))
    try fm.createDirectory(at: root.appendingPathComponent("wt"), withIntermediateDirectories: true)
    try Data("gitdir: x".utf8).write(to: root.appendingPathComponent("wt/.git"))
    defer { try? fm.removeItem(at: root) }
    let found = ProjectScanner.scan(root).map { URL(fileURLWithPath: $0).lastPathComponent }
    #expect(found == ["app", "site"])
}

/// Real call through your Claude login. Run with PETALPAL_LIVE=1 swift test.
@Test(.enabled(if: ProcessInfo.processInfo.environment["PETALPAL_LIVE"] != nil))
func streamsFromClaude() async throws {
    var chunks = 0
    let text = try await Brain.stream("Reply with exactly: hello petal", cwd: nil, tools: []) { _ in chunks += 1 }
    #expect(text.lowercased().contains("hello petal"))
    #expect(chunks > 0)
}

@Test func findsSentenceEndsForSpeaking() {
    let t = Array("Sure thing! The build is green. Next we")
    #expect(VoiceChat.lastSentenceEnd(t, from: 0) == 30)       // "...green." is the last finished sentence
    #expect(VoiceChat.lastSentenceEnd(t, from: 31) == nil)     // "Next we" isn't finished yet
    #expect(VoiceChat.lastSentenceEnd(Array("No end yet"), from: 0) == nil)
}

@Test func picksAnEnglishVoice() {
    #expect(VoiceSettings.current?.language.hasPrefix("en") == true)
    #expect(!VoiceSettings.choices.isEmpty)
}
