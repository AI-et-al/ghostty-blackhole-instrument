import Foundation
import QuartzCore

/// One live session and the instrument frame last read for it.
final class Session {
    let id: String
    let slot: Int
    let phase: Double
    let appearedAt: Double
    var goneAt: Double?
    var frame: Frame?
    var cursor = RGB(0, 0, 0), prevCursor = RGB(0, 0, 0)
    var changedAt = 0.0
    var fillPrev = 0.0
    var transcript: String?
    var tty: String?
    var info: [String: Any] = [:]         // the bridge's state file, for the hover legend
    var name: SessionName?                // what the desktop app calls it, once found
    var shown = false                     // has a hole right now (see SessionStore.onlyInView)
    var shownAt = 0.0                     // when that last became true ...
    var hiddenAt: Double?                 // ... and when it last stopped being true
    var stateStamp: Date?
    var sawState = false
    var tickedStamp: String?
    var ticking = false
    var lastTickAt = 0.0
    var lastTranscriptSearch = 0.0

    init(id: String, slot: Int, now: Double) {
        self.id = id
        self.slot = slot
        self.appearedAt = now
        // A fixed per-session offset into the drift pattern, so holes do not move in step.
        phase = Double(id.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31 &+ $1.value) % 9973 }) * 0.37
    }

    /// Mirrors what Ghostty does on an OSC 12 colour change: the old colour becomes
    /// "previous" and the change clock restarts, which the shader glides against.
    func apply(_ f: Frame, now: Double) {
        guard f != frame else { return }
        let c = Wire.cursor(f)
        if let old = frame {
            if c != cursor {
                prevCursor = cursor
                fillPrev = Double(old.fill) / 250.0
                changedAt = now
            }
        } else {
            prevCursor = c                       // first sight: appear at the target, no glide
            fillPrev = Double(f.fill) / 250.0
            changedAt = now
        }
        cursor = c
        frame = f
    }

    /// What to call this session where a person reads it: the legend and the menu.
    var label: String {
        if id == "demo" { return "Demo session" }
        return name?.title ?? "Session " + id.prefix(8)
    }

    var hole: HoleState? {
        guard let f = frame else { return nil }
        var h = HoleState(id: id, slot: slot, t0: appearedAt, phase: phase)
        h.cursor = cursor; h.prevCursor = prevCursor; h.changedAt = changedAt
        h.fillCur = Double(f.fill) / 250.0; h.fillPrev = fillPrev
        h.palette = Wire.palette(f)
        h.appearedAt = appearedAt; h.goneAt = goneAt
        return h
    }
}

/// Finds the Claude desktop sessions that are running, keeps their instrument state
/// fresh by running the bridge, and reads the frames back.
///
/// A Code-tab session is a `claude` process that the desktop app starts from one of
/// its own bundled copies under ~/Library/Application Support/Claude/ (claude-code/,
/// claude-code-fixed/, ...), with no terminal. Claude Code's hooks still fire for it, so the bridge already writes a
/// state file, but nothing refreshes context fill, burn or heat: in a terminal that is
/// the status line's job, and the desktop app has none. This class does that part.
final class SessionStore {
    let stateDir = NSHomeDirectory() + "/.cache/blackhole-instrument"
    let bridge: String
    let maxHoles: Int
    var log: (String) -> Void = { _ in }
    private(set) var sessions: [String: Session] = [:]
    private var scanning = false
    private var lastScan = 0.0
    private let demo: Bool
    private let pinned: [String]
    private let scanDesktop: Bool
    private var demoStart = 0.0
    private let titles = SessionTitles()
    private var naming = false
    private var lastNaming = 0.0
    /// Draw a hole only for the session the desktop app has on screen, not for every
    /// running one. Pinned sessions and the demo were asked for by name: always drawn.
    var onlyInView = true
    /// The session the app last brought into view; nil until the records have been read.
    private(set) var inView: String?

    init(bridge: String, maxHoles: Int, demo: Bool, pinned: [String], scanDesktop: Bool) {
        self.scanDesktop = scanDesktop
        self.bridge = bridge
        self.maxHoles = maxHoles
        self.demo = demo
        self.pinned = pinned
    }

    var holes: [HoleState] {
        let all = sessions.values.sorted { $0.appearedAt < $1.appearedAt }
        guard onlyInView else { return all.compactMap { $0.hole } }
        // One hole at a time lives in the home corner whichever session it belongs
        // to; a hole on its way out keeps the corner it had.
        var out: [HoleState] = [], next = 0
        for s in all {
            guard var h = s.hole else { continue }
            if s.shown {
                h.slot = next; next += 1
                h.appearedAt = max(h.appearedAt, s.shownAt)
            } else if let hidden = s.hiddenAt, CACurrentMediaTime() - hidden < 1.0 {
                h.slot = 0
                h.goneAt = min(h.goneAt ?? hidden, hidden)
            } else { continue }
            out.append(h)
        }
        return out
    }

    func wantsHole(_ s: Session) -> Bool {
        !onlyInView || s.id == "demo" || pinned.contains(s.id) || s.id == inView
    }

    /// Call a few times a second on the main thread.
    func poll() {
        let now = CACurrentMediaTime()
        if demo { stepDemo(now) }
        if now - lastScan > 2.0, !scanning {
            lastScan = now
            scanning = true
            DispatchQueue.global(qos: .utility).async {
                let found = self.scanDesktop ? SessionStore.scanProcesses() : (named: [], unnamed: 0)
                DispatchQueue.main.async {
                    self.scanning = false
                    self.reconcile(named: found.named, unnamed: found.unnamed)
                }
            }
        }
        for s in sessions.values where s.goneAt == nil && s.id != "demo" { refresh(s, now) }
        nameSessions(now)
        for s in sessions.values {
            let want = s.goneAt == nil && wantsHole(s)
            if want, !s.shown { s.shownAt = now; s.hiddenAt = nil }
            if !want, s.shown { s.hiddenAt = s.goneAt ?? now }
            s.shown = want
        }
        for (id, s) in sessions { if let g = s.goneAt, now - g > 1.0 { sessions[id] = nil } }
    }

    // ------------------------------------------------------------ discovery --

    /// Session ids of the desktop app's running `claude` processes, plus how many
    /// of those processes do not name a session on their command line.
    static func scanProcesses() -> (named: [String], unnamed: Int) {
        let out = run("/bin/ps", ["-axww", "-o", "pid=,command="]) ?? ""
        // .../Claude/claude-code/<version>/..., and since late 2026 also .../Claude/claude-code-fixed/a/...
        let prefix = NSHomeDirectory() + "/Library/Application Support/Claude/claude-code"
        let re = try! NSRegularExpression(pattern: "--(?:resume|session-id)[= ]([0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})")
        var named: [String] = [], unnamed = 0
        for line in out.split(separator: "\n") {
            let t = line.drop { $0 == " " }
            guard let sp = t.firstIndex(of: " ") else { continue }
            let cmd = String(t[t.index(after: sp)...])
            guard cmd.hasPrefix(prefix), cmd.contains("/MacOS/claude ") else { continue }   // skips the app's `disclaimer` wrapper
            let ns = cmd as NSString
            if let m = re.firstMatch(in: cmd, range: NSRange(location: 0, length: ns.length)) {
                named.append(ns.substring(with: m.range(at: 1)).lowercased())
            } else {
                unnamed += 1
            }
        }
        return (named, unnamed)
    }

    private func reconcile(named: [String], unnamed: Int) {
        let now = CACurrentMediaTime()
        var live = Set(named)
        // --session: any other session the bridge is tracking, for as long as its state file exists
        for id in pinned where FileManager.default.fileExists(atPath: statePath(id)) { live.insert(id) }
        // A process can outlive the id it was started with (/clear starts a new
        // session in place), and a brand-new session may not name one at all. Those
        // are matched to the newest terminal-less state files nobody else claims.
        var orphans = unnamed
        for id in named where sessions[id]?.sawState == true && !FileManager.default.fileExists(atPath: statePath(id)) {
            live.remove(id)
            orphans += 1
        }
        if orphans > 0 {
            for id in terminalLessStates() where !live.contains(id) && orphans > 0 {
                live.insert(id)
                orphans -= 1
            }
        }
        for id in live.sorted() {
            if let s = sessions[id] { s.goneAt = nil; continue }
            guard sessions.values.filter({ $0.goneAt == nil }).count < maxHoles else { break }
            sessions[id] = Session(id: id, slot: freeSlot(), now: now)
            log("session \(id.prefix(8)) is live")
        }
        for (id, s) in sessions where id != "demo" && !live.contains(id) && s.goneAt == nil {
            s.goneAt = now
            log("session \(id.prefix(8)) ended")
        }
    }

    /// Titles change (the app renames a session once it knows what it is about) and so
    /// does the session on screen, so both are read again about once a second, off
    /// the main thread. After the first pass that is a directory listing and, as a
    /// rule, one record to parse.
    private func nameSessions(_ now: Double) {
        guard !naming, now - lastNaming > 1 else { return }
        let ids = Set(sessions.values.filter { $0.goneAt == nil && $0.id != "demo" }.map { $0.id })
        guard !ids.isEmpty else { return }
        lastNaming = now
        naming = true
        DispatchQueue.global(qos: .utility).async {
            let found = self.titles.lookup(ids)
            DispatchQueue.main.async {
                self.naming = false
                for (id, name) in found.names { self.sessions[id]?.name = name }
                if found.focused != self.inView {
                    self.inView = found.focused
                    self.log("in view: " + (found.focused.map { self.sessions[$0]?.label ?? "a session with no hole (\($0.prefix(8)))" } ?? "nothing"))
                }
            }
        }
    }

    private func freeSlot() -> Int {
        let used = Set(sessions.values.filter { $0.goneAt == nil }.map { $0.slot })
        return (0..<4).first { !used.contains($0) } ?? sessions.count % 4
    }

    /// State files the bridge wrote for sessions with no terminal, newest first.
    private func terminalLessStates() -> [String] {
        let fm = FileManager.default
        var found: [(String, Date)] = []
        for name in (try? fm.contentsOfDirectory(atPath: stateDir)) ?? [] where name.hasSuffix(".json") {
            if name.hasPrefix("legend") || name.hasPrefix("panel-") { continue }
            let path = stateDir + "/" + name
            guard let state = readJSON(path), let m = mtime(path), Date().timeIntervalSince(m) < 12 * 3600 else { continue }
            let tty = state["tty"] as? String
            if tty == nil || tty == "/dev/null" { found.append((String(name.dropLast(5)), m)) }
        }
        return found.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    // -------------------------------------------------------------- refresh --

    private func statePath(_ id: String) -> String { stateDir + "/" + id + ".json" }

    private func refresh(_ s: Session, _ now: Double) {
        let path = statePath(s.id)
        if let m = mtime(path), m != s.stateStamp, let state = readJSON(path) {
            s.stateStamp = m
            s.sawState = true
            if let t = state["transcript"] as? String { s.transcript = t }
            s.tty = state["tty"] as? String
            s.info = state
            if let fj = state["frame"] as? [String: Any], let f = Frame(json: fj) { s.apply(f, now: now) }
        }
        if s.transcript == nil, now - s.lastTranscriptSearch > 5 {
            s.lastTranscriptSearch = now
            s.transcript = findTranscript(s.id)
        }
        guard let transcript = s.transcript, !s.ticking, now - s.lastTickAt > 1.5 else { return }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: transcript) else { return }
        let stamp = "\(attrs[.size] ?? 0)/\((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        guard stamp != s.tickedStamp else { return }
        s.tickedStamp = stamp
        s.ticking = true
        s.lastTickAt = now
        tick(s, transcript)
    }

    /// One bridge tick: Tokenograph reads the transcript, the bridge derives the frame
    /// and saves it to the state file. The bridge also writes the frame as escape
    /// sequences; a desktop session has no terminal, so those are sent to /dev/null
    /// (left to itself the bridge would try /dev/tty, which is whatever terminal this
    /// helper happened to be started from). A pinned terminal session keeps its own.
    private func tick(_ s: Session, _ transcript: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bridge)
        let tty = s.tty.flatMap { $0.hasPrefix("/dev/tty") ? $0 : nil } ?? "/dev/null"
        p.arguments = ["tick", "--session", s.id, "--transcript", transcript, "--tty", tty]
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        p.terminationHandler = { _ in DispatchQueue.main.async { s.ticking = false } }
        do { try p.run() } catch {
            s.ticking = false
            log("could not run the bridge at \(bridge): \(error.localizedDescription)")
        }
    }

    /// Open Tokenograph's live panel for a session, through the bridge (which starts
    /// one local server per session and reuses it). What a click on the legend does.
    func openPanel(_ id: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bridge)
        p.arguments = ["panel", id]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { log("could not run the bridge at \(bridge): \(error.localizedDescription)") }
    }

    private func findTranscript(_ id: String) -> String? {
        let root = NSHomeDirectory() + "/.claude/projects"
        for dir in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] {
            let p = "\(root)/\(dir)/\(id).jsonl"
            if FileManager.default.fileExists(atPath: p) { return p }
        }
        return nil
    }

    // ----------------------------------------------------------------- demo --

    /// `--demo`: a made-up session that fills up, works, loses its cache, flares and
    /// compacts on a one-minute loop. For looking at the overlay without waiting.
    private func stepDemo(_ now: Double) {
        if sessions["demo"] == nil {
            demoStart = now
            sessions["demo"] = Session(id: "demo", slot: freeSlot(), now: now)
        }
        guard let s = sessions["demo"] else { return }
        let u = (now - demoStart).truncatingRemainder(dividingBy: 60)
        var f = Frame()
        let fill = u < 46 ? 0.04 + 0.62 * smoothstep(0, 46, u) : 0.12
        f.fill = Int((fill * 100).rounded() / 100 * 250)
        let working = (u > 4 && u < 26) || (u > 30 && u < 44) || u > 50
        f.burn = working ? Int(70 + 150 * smoothstep(4, 20, u)) : 0
        f.heat = u > 30 && u < 40 ? Int(60 + 195 * smoothstep(31, 40, u)) : 255
        if u >= 30 && u < 37 { f.kind = 1; f.mag = 3; f.ageHalf = min(15, Int((u - 30) * 2)) }
        if u >= 46 && u < 53 { f.kind = 2; f.mag = 3; f.ageHalf = min(15, Int((u - 46) * 2)) }
        guard let old = s.frame else { s.apply(f, now: now); return }
        f.burnFrom = old.burn; f.heatFrom = old.heat; f.tick = old.tick
        if f.fill == old.fill && f.burn == old.burn && f.heat == old.heat
            && f.kind == old.kind && f.mag == old.mag && f.ageHalf == old.ageHalf { return }
        f.tick = old.tick ^ 1
        s.apply(f, now: now)
    }
}

// ------------------------------------------------------------------ helpers --

func mtime(_ path: String) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
}

func readJSON(_ path: String) -> [String: Any]? {
    guard let d = FileManager.default.contents(atPath: path) else { return nil }
    return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
}

func run(_ exe: String, _ args: [String]) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(data: data, encoding: .utf8)
}
