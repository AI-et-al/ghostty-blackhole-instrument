import Foundation

/// What the desktop app calls a session: the title in its sidebar, and the folder it
/// works in. A hole is drawn per running session, not for the one on screen, so
/// without a name there is no telling whose hole it is.
struct SessionName: Equatable {
    var title: String
    var folder: String?           // the working folder's name; nil for a session without a project folder
}

/// Reads the names from the desktop app's own session records:
/// ~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/local_*.json,
/// each of which carries the Claude Code session id it belongs to ("cliSessionId").
/// The records are big (hundreds of kB) and there are many, so a record is parsed once
/// per change, newest first, and the search stops as soon as every id asked for is found.
final class SessionTitles {
    private let root: String
    private var cache: [String: (stamp: Date, id: String?, name: SessionName?)] = [:]   // by record path

    init(root: String = NSHomeDirectory() + "/Library/Application Support/Claude/claude-code-sessions") {
        self.root = root
    }

    /// Names for these Claude Code session ids. Not for the main thread.
    func lookup(_ ids: Set<String>) -> [String: SessionName] {
        var found: [String: SessionName] = [:]
        guard !ids.isEmpty else { return found }
        var seen = Set<String>()
        for (path, stamp) in records() {
            seen.insert(path)
            if cache[path]?.stamp != stamp { cache[path] = Self.read(path, stamp) }
            guard let entry = cache[path], let id = entry.id, ids.contains(id), found[id] == nil else { continue }
            if let name = entry.name { found[id] = name }
            if found.count == ids.count { return found }      // the rest are older: leave them unread
        }
        for path in cache.keys where !seen.contains(path) { cache[path] = nil }
        return found
    }

    /// Every record with its modification date, newest first.
    private func records() -> [(String, Date)] {
        let fm = FileManager.default
        var out: [(String, Date)] = []
        for account in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
            for org in (try? fm.contentsOfDirectory(atPath: root + "/" + account)) ?? [] {
                let dir = root + "/" + account + "/" + org
                for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasPrefix("local_") && name.hasSuffix(".json") {
                    let path = dir + "/" + name
                    if let m = mtime(path) { out.append((path, m)) }
                }
            }
        }
        return out.sorted { $0.1 > $1.1 }
    }

    private static func read(_ path: String, _ stamp: Date) -> (stamp: Date, id: String?, name: SessionName?) {
        guard let j = readJSON(path), let id = (j["cliSessionId"] as? String)?.lowercased() else { return (stamp, nil, nil) }
        return (stamp, id, name(title: j["title"] as? String, cwd: j["cwd"] as? String))
    }

    static func name(title: String?, cwd: String?) -> SessionName? {
        var folder: String?
        // A session started without a folder works in a scratch folder the app made;
        // its name says nothing.
        if let cwd, !cwd.isEmpty, !cwd.contains("/Claude/scratch-workspaces/") {
            folder = URL(fileURLWithPath: cwd).lastPathComponent
        }
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return SessionName(title: t, folder: folder) }
        if let folder { return SessionName(title: folder, folder: nil) }
        return nil
    }
}
