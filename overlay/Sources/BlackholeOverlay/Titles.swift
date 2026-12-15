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
///
/// The same records say which session is on screen: the app stamps a record's
/// "lastFocusedAt" when its session is brought into view, so the one stamped last is
/// the one being looked at.
final class SessionTitles {
    private typealias Entry = (stamp: Date, id: String?, name: SessionName?, focusedAt: Double)
    private let root: String
    private var cache: [String: Entry] = [:]          // by record path

    init(root: String = NSHomeDirectory() + "/Library/Application Support/Claude/claude-code-sessions") {
        self.root = root
    }

    /// Names for these Claude Code session ids, and the id of the session the app
    /// last brought into view (which need not be one of them). Not for the main thread.
    func lookup(_ ids: Set<String>) -> (names: [String: SessionName], focused: String?) {
        var found: [String: SessionName] = [:]
        var named = Set<String>()
        var focused: String?, focusedAt = 0.0
        var seen = Set<String>()
        var complete = true
        for (path, stamp) in records() {
            // A record is written when its session is focused, so one last written
            // before the latest focus seen so far cannot hold a later one; and once
            // every id is accounted for as well, the older records can stay unread.
            if named.count == ids.count, stamp.timeIntervalSince1970 * 1000 < focusedAt { complete = false; break }
            seen.insert(path)
            if cache[path]?.stamp != stamp { cache[path] = Self.read(path, stamp) }
            guard let entry = cache[path], let id = entry.id else { continue }
            if entry.focusedAt > focusedAt { focusedAt = entry.focusedAt; focused = id }
            if ids.contains(id), !named.contains(id) {
                named.insert(id)
                if let name = entry.name { found[id] = name }
            }
        }
        if complete { for path in cache.keys where !seen.contains(path) { cache[path] = nil } }
        return (found, focused)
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

    private static func read(_ path: String, _ stamp: Date) -> Entry {
        guard let j = readJSON(path), let id = (j["cliSessionId"] as? String)?.lowercased() else { return (stamp, nil, nil, 0) }
        return (stamp, id, name(title: j["title"] as? String, cwd: j["cwd"] as? String),
                (j["lastFocusedAt"] as? NSNumber)?.doubleValue ?? 0)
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
