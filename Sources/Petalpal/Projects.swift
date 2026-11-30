import Foundation

struct Project: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var folder: String = ""   // optional local folder (repo, docs)
    var note: String = ""     // pinned context you write yourself
}

enum ProjectStore {
    static let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Petalpal")
    static let file = dir.appendingPathComponent("projects.json")

    static func load() -> [Project] {
        guard let d = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Project].self, from: d)) ?? []
    }

    static func save(_ projects: [Project]) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(projects).write(to: file, options: .atomic)
    }
}

/// Builds the context blob sent with every prompt: your note, a file tree, README and top docs.
/// Claude can also Read/Grep the folder itself when it needs more.
enum ContextBuilder {
    static let skip: Set<String> = ["node_modules", ".git", "build", "dist", ".build", "venv", ".venv", "__pycache__", "Pods", "DerivedData", ".next", "coverage", "vendor"]

    static func build(_ p: Project) -> String {
        var out = "PROJECT: \(p.name)\n"
        if !p.note.isEmpty { out += "\nMY NOTES:\n\(p.note)\n" }
        guard !p.folder.isEmpty else { return out }
        let root = URL(fileURLWithPath: (p.folder as NSString).expandingTildeInPath)
        out += "\nFOLDER: \(root.path)\nFILE TREE (depth 2):\n" + tree(root)
        var budget = 24_000
        for f in docs(root) {
            guard budget > 500, let s = try? String(contentsOf: f, encoding: .utf8) else { continue }
            let chunk = String(s.prefix(min(budget, 8_000)))
            out += "\n--- \(f.path.replacingOccurrences(of: root.path + "/", with: "")) ---\n\(chunk)\n"
            budget -= chunk.count
        }
        return out
    }

    private static func tree(_ root: URL) -> String {
        var lines: [String] = []
        func walk(_ u: URL, _ depth: Int) {
            guard depth < 2, lines.count < 160,
                  let items = try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
            for i in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where !skip.contains(i.lastPathComponent) {
                let isDir = (try? i.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                lines.append(String(repeating: "  ", count: depth) + i.lastPathComponent + (isDir ? "/" : ""))
                if isDir { walk(i, depth + 1) }
            }
        }
        walk(root, 0)
        return lines.joined(separator: "\n") + "\n"
    }

    /// README first, then other markdown in the root and docs/.
    private static func docs(_ root: URL) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        for d in [root, root.appendingPathComponent("docs")] {
            let items = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            found += items.filter { ["md", "txt"].contains($0.pathExtension.lowercased()) }
        }
        return found.sorted { a, b in
            let ra = a.lastPathComponent.lowercased().hasPrefix("readme"), rb = b.lastPathComponent.lowercased().hasPrefix("readme")
            return ra != rb ? ra : a.path < b.path
        }
    }
}
