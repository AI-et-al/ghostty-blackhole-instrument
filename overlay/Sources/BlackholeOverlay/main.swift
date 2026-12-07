// BlackholeOverlay: the black hole instrument for Claude desktop sessions.
//
// Ghostty runs the instrument shader over a terminal's own pixels. The desktop app
// has no such hook, so this helper captures the screen, runs the same shader over
// that picture and draws the result in a transparent, click-through window on top.
// One hole per running Code-tab session, sized by that session's context fill.
import AppKit

struct Options {
    var shader = ""
    var bridge = ""
    var config = NSHomeDirectory() + "/.config/blackhole-instrument/overlay.json"
    var demo = false
    var verbose = false
    var quitAfter: Double?
    var sessions: [String] = []
    var onlyPinned = false
    var legendTest = false
    var knobTest = false
    var menuTest = false

    static func parse(_ argv: [String]) -> Options {
        var o = Options()
        var i = 1
        func value() -> String? { i += 1; return i < argv.count ? argv[i] : nil }
        while i < argv.count {
            switch argv[i] {
            case "--shader": o.shader = value() ?? ""
            case "--bridge": o.bridge = value() ?? ""
            case "--config": o.config = value() ?? o.config
            case "--quit-after": o.quitAfter = Double(value() ?? "")
            case "--session": if let v = value() { o.sessions.append(v) }
            case "--only-pinned": o.onlyPinned = true
            case "--legend-test": o.legendTest = true    // show the hover legend without a pointer on the hole
            case "--knob-test": o.legendTest = true; o.knobTest = true   // and then turn its knob
            case "--menu-test": o.menuTest = true        // after a few seconds, print what the menu bar menu would show
            case "--demo": o.demo = true
            case "--verbose": o.verbose = true
            default:
                FileHandle.standardError.write("""
                usage: BlackholeOverlay [--demo] [--verbose] [--session id]... [--only-pinned] [--shader file.glsl]
                                        [--bridge blackhole_instrument.py] [--config overlay.json] [--quit-after seconds]
                  --demo        add a made-up session that runs through every read-out
                  --session id  also show a session the bridge is tracking (the name of its state file)
                  --only-pinned do not look for desktop sessions; show only --session and --demo holes

                """.data(using: .utf8)!)
                exit(argv[i] == "--help" ? 0 : 2)
            }
            i += 1
        }
        // By default, use the checkout this binary was built in.
        if o.shader.isEmpty || o.bridge.isEmpty, let root = Options.checkoutRoot() {
            if o.shader.isEmpty { o.shader = root + "/shader/blackhole-instrument.glsl" }
            if o.bridge.isEmpty { o.bridge = root + "/blackhole_instrument.py" }
        }
        return o
    }

    static func checkoutRoot() -> String? {
        var url = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        if let exe = Bundle.main.executableURL { url = exe.resolvingSymlinksInPath() }
        for _ in 0..<8 {
            url = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: url.path + "/shader/blackhole-instrument.glsl") { return url.path }
        }
        return nil
    }
}

/// ~/.config/blackhole-instrument/overlay.json, all keys optional. See the README.
struct Config {
    /// The switch. Off: no hole, no screen capture, no looking for sessions.
    var enabled = true
    var menuBar = true                                // the switch as a menu bar icon
    var shortcut = true                               // and as a system-wide key, HotKey.label
    /// "focused": a hole only for the session the app has on screen. "all": one for
    /// every running session.
    var show = "focused"
    /// "window": the hole lives inside the Claude window, as it lives inside a terminal.
    /// "display": it has the whole screen.
    var surface = "window"
    /// Show the hole only while Claude is the frontmost app.
    var onlyWhenActive = true
    var sizeScale = 0.6                               // multiplies HOLE_RADIUS
    var lensReach = 4.0                               // how far the bending spreads, in shadow radii; the shader's own is 7
    var tunables: [String: Double] = [:]              // shader constants to override for the overlay only
    var alpha: (Float, Float) = (0.012, 0.06)         // colour difference at which a lensed pixel starts / finishes covering the screen
    var maxHoles = 6
    var fps = 60.0                                    // frame-rate cap; the display's own rate is the ceiling
    var app = "com.anthropic.claudefordesktop"

    static func load(_ path: String) -> Config {
        var c = Config()
        let j = readJSON(path) ?? [:]
        if let v = j["enabled"] as? Bool { c.enabled = v }
        if let v = j["menu_bar"] as? Bool { c.menuBar = v }
        if let v = j["shortcut"] as? Bool { c.shortcut = v }
        if let v = j["show"] as? String, v == "focused" || v == "all" { c.show = v }
        if let v = j["surface"] as? String, v == "window" || v == "display" { c.surface = v }
        if let v = j["only_when_active"] as? Bool { c.onlyWhenActive = v }
        // A display is not a window: there the hole may roam further and the Dock strip is all that is kept clear.
        if c.surface == "display" { c.sizeScale = 0.4; c.lensReach = 7; c.tunables = ["WORK_AREA": 0.08] }
        // In a window the hole grows as it does in a terminal, but keeps to its side: the
        // roam box covers under half of the window, not all of it.
        else { c.tunables = ["TOKEN_REACH": 0.45] }
        if let v = (j["size_scale"] as? NSNumber)?.doubleValue, v > 0 { c.sizeScale = v }
        if let v = (j["lens_reach"] as? NSNumber)?.doubleValue, v >= 1 { c.lensReach = v }
        if let t = j["tunables"] as? [String: NSNumber] { for (k, v) in t { c.tunables[k] = v.doubleValue } }
        if let a = j["alpha"] as? [NSNumber], a.count == 2 { c.alpha = (a[0].floatValue, a[1].floatValue) }
        if let m = (j["max_holes"] as? NSNumber)?.intValue, m > 0 { c.maxHoles = m }
        if let f = (j["fps"] as? NSNumber)?.doubleValue, f >= 1 { c.fps = f }
        if let v = j["app"] as? String, !v.isEmpty { c.app = v }
        return c
    }
}

/// Apply the overlay's overrides to the shader text, the way the tuner edits it:
/// `const float NAME = value;` lines, plus the one literal that sets how far the
/// lensing spreads. The file on disk is never written. Returns the reach in effect.
func prepareShader(_ source: String, _ config: Config, log: (String) -> Void) -> (body: String, lensReach: Double, knob: Bool) {
    var s = source
    var overrides = config.tunables
    func pattern(_ name: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: "(const\\s+float\\s+\(name)\\s*=\\s*)([^;]+);")
    }
    if overrides["HOLE_RADIUS"] == nil {
        let ns = s as NSString
        if let m = pattern("HOLE_RADIUS").firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
           let base = Double(ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)) {
            overrides["HOLE_RADIUS"] = base * config.sizeScale
        }
    }
    for (name, v) in overrides {
        let ns = s as NSString
        s = pattern(name).stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length),
                                                   withTemplate: "$1" + String(format: "%.6f", v) + ";")
    }
    var reach = 7.0
    if config.lensReach != 7 {
        let window = "plen / (7.0 * rh)"                 // in: float window = exp(-pow(plen / (7.0 * rh), 2.0));
        if s.contains(window) {
            s = s.replacingOccurrences(of: window, with: String(format: "plen / (%.4f * rh)", config.lensReach))
            reach = config.lensReach
        } else {
            log("the shader's lensing window has changed shape; lens_reach is ignored")
        }
    }
    // The shader bundles the disk's whole look as one DiskLook and starts from the
    // file's constants. Feeding that bundle from uniforms instead is what lets the
    // legend's knob change, and blend, looks without recompiling anything.
    let start = "DiskLook L = LOOK_DEFAULT;"
    let knob = s.contains(start)
    if knob {
        s = s.replacingOccurrences(of: start, with: "DiskLook L = DiskLook(" + (0..<14).map { "ovlLook[\($0)]" }.joined(separator: ", ") + ");")
    } else {
        log("the shader no longer starts its disk from LOOK_DEFAULT; the look knob is off")
    }
    return (s, reach, knob)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let options: Options
    var config: Config
    let scene = Scene()
    let capture = ScreenCapture()
    let store: SessionStore
    var layer: HoleLayer?
    var window: NSWindow?
    var displayID: CGDirectDisplayID = 0
    var pixelWidth = 0, pixelHeight = 0
    var visible = false
    var revealPending = false
    var shaderStamp: Date?
    var configStamp: Date?
    var lastPoll = 0.0
    var lastFileCheck = 0.0
    var captureRetryAt = 0.0
    var lastFrames = 0
    lazy var legend: HoverLegend = {
        let l = HoverLegend(above: .screenSaver)
        l.onOpen = { [weak self] id in self?.store.openPanel(id) }
        l.onKnob = { [weak self] value, finished in self?.setLook(value, finished: finished) }
        return l
    }()
    var screen: NSScreen?
    var looks: [Look] = []            // what the knob turns through
    var lookAt = 0.0                  // the knob's position in `looks`
    var knobWorks = false
    var knobTestAt: Double?
    let statusMenu = StatusMenu()
    let hotKey = HotKey()
    var hotKeyRefused = false
    var lastDebug = 0.0

    init(options: Options) {
        self.options = options
        config = Config.load(options.config)
        store = SessionStore(bridge: options.bridge, maxHoles: config.maxHoles, demo: options.demo,
                             pinned: options.sessions, scanDesktop: !options.onlyPinned)
    }

    func log(_ s: String) { print("blackhole-overlay: " + s) }
    func debug(_ s: String) { if options.verbose { log(s) } }

    func applicationDidFinishLaunching(_ note: Notification) {
        guard FileManager.default.isReadableFile(atPath: options.shader) else {
            log("no shader at '\(options.shader)'; pass --shader")
            exit(1)
        }
        capture.log = { [weak self] s in self?.debug(s) }
        capture.onStop = { [weak self] why in
            guard let self else { return }
            self.log("screen capture is not running: \(why). If this is the first run, allow BlackholeOverlay under "
                     + "System Settings > Privacy & Security > Screen & System Audio Recording. Trying again in 5 s.")
            self.captureRetryAt = CACurrentMediaTime() + 5
        }
        store.log = { [weak self] s in self?.log(s) }
        statusMenu.isOn = { [weak self] in self?.config.enabled ?? true }
        statusMenu.tracked = { [weak self] in self?.trackedLines() ?? [] }
        statusMenu.onToggle = { [weak self] in self?.toggle() }
        statusMenu.onlyInView = { [weak self] in self?.config.show != "all" }
        statusMenu.onToggleInView = { [weak self] in
            guard let self else { return }
            self.config.show = self.config.show == "all" ? "focused" : "all"
            if self.save("show", self.config.show) { self.configStamp = mtime(self.options.config) }
            self.applySwitch()
        }
        statusMenu.onOpen = { [weak self] id in self?.store.openPanel(id) }
        hotKey.onPress = { [weak self] in self?.toggle() }
        applySwitch()
        if !config.enabled { log("switched off (\"enabled\": false in \(options.config))") }
        // React to an app switch at once, not at the next tick.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] _ in self?.step() }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(timer, forMode: .common)
        if options.menuTest {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.log(self?.statusMenu.describe() ?? "") }
        }
        if let q = options.quitAfter {
            DispatchQueue.main.asyncAfter(deadline: .now() + q) { NSApp.terminate(nil) }
        }
        log("watching for Claude desktop sessions" + (options.demo ? " (plus the demo hole)" : ""))
    }

    func applicationWillTerminate(_ note: Notification) { capture.stop() }

    /// Twenty times a second: cheap, and what keeps the hole glued to a window being dragged.
    func step() {
        let now = CACurrentMediaTime()
        // Two stats, twice a second: what makes a switch flipped from outside
        // (scripts/switch.py overlay off, or an edit to the file) take at once.
        if now - lastFileCheck > 0.5 {
            lastFileCheck = now
            if mtime(options.shader) != shaderStamp || mtime(options.config) != configStamp {
                let was = config.enabled
                loadShader()
                if was != config.enabled { log(config.enabled ? "switched on" : "switched off") }
            }
        }
        guard config.enabled else {
            if visible { hide() }
            return
        }
        if now - lastPoll >= 0.25 {
            lastPoll = now
            store.poll()
            scene.update { $0.holes = self.store.holes }
        }
        if now - lastDebug > 2 {
            lastDebug = now
            if options.verbose, visible, let layer {
                let st = scene.snapshot()
                debug("\(st.holes.count) hole(s), \((layer.framesDrawn - lastFrames) / 2) fps, capture \(capture.take() == nil ? "waiting" : "live"), "
                      + "surface \(Int(st.surface.width)) x \(Int(st.surface.height)) px at \(Int(st.surface.minX)),\(Int(st.surface.minY))")
                lastFrames = layer.framesDrawn
                for h in st.holes { debug("  \(h.id.prefix(8)) corner \(h.slot) fill \(Int(h.fillCur * 100))% \"\(store.sessions[h.id]?.label ?? "")\"") }
            }
        }
        guard !store.holes.isEmpty, let place = surface() else {
            if visible { hide() }
            return
        }
        show(on: place.screen)
        screen = place.screen
        scene.update { $0.surface = place.rect }
        if !revealPending {
            let state = scene.snapshot()
            let spots = state.holes.filter { $0.goneAt == nil }.compactMap { h in holeSpot(h, state, now: now).map { (id: h.id, spot: $0) } }
            legend.knob = knobWorks && looks.count > 1 ? KnobSpec(title: "Disk", labels: looks.map { $0.name }, value: lookAt) : nil
            legend.update(spots: spots, sessions: store.sessions, screen: place.screen, now: now, force: options.legendTest)
            if options.knobTest, knobTestAt == nil { knobTestAt = now + 4 }
            if let at = knobTestAt, now >= at { knobTestAt = .greatestFiniteMagnitude; log(legend.turnKnobForTest()) }
        }
        if revealPending, capture.take() != nil {
            // Fresh pixels have arrived, so nothing stale can flash: fade in.
            revealPending = false
            scene.update { $0.shownAt = now }
            window?.alphaValue = 1
        }
        if !capture.running, now >= captureRetryAt { startCapture() }
    }

    func loadShader() {
        shaderStamp = mtime(options.shader)
        configStamp = mtime(options.config)
        config = Config.load(options.config)
        guard let source = try? String(contentsOfFile: options.shader, encoding: .utf8) else { return }
        let prepared = prepareShader(source, config) { [weak self] s in self?.log(s) }
        let tunables = Tunables.parse(prepared.body)
        // The knob starts where the shader file is (so the overlay matches Ghostty until
        // it is turned), or where it was last left.
        let found = Looks.available(shader: Looks.fromShader(tunables))
        looks = found.looks
        knobWorks = prepared.knob
        lookAt = Double(found.shaderIndex)
        if let saved = readJSON(options.config)?["look"] { lookAt = position(of: saved) ?? lookAt }
        scene.update {
            $0.tunables = tunables
            $0.lensReach = prepared.lensReach
            $0.mirrorDown = self.config.surface == "display"
            $0.look = Looks.blend(self.looks, at: self.lookAt)
        }
        layer?.alphaBand = config.alpha
        layer?.minInterval = config.fps >= 119 ? 0 : 1.0 / config.fps
        layer?.setShader(prepared.body)
        applySwitch()
    }

    // --------------------------------------------------------------- switch --

    /// Make the menu bar icon and the shortcut match the settings.
    func applySwitch() {
        store.onlyInView = config.show != "all"
        statusMenu.setPresent(config.menuBar)
        if config.shortcut {
            if !hotKey.isRegistered, !hotKeyRefused, !hotKey.register() {
                hotKeyRefused = true                    // say it once, not twice a second
                log("could not take \(HotKey.label) for the switch; something else has it")
            }
        } else {
            hotKey.unregister()
            hotKeyRefused = false
        }
        statusMenu.shortcutShown = hotKey.isRegistered
        statusMenu.refresh()
    }

    /// Flip the switch and write it down, so that it is still where it was left after
    /// a restart. Off hides the hole and stops the screen capture at once.
    func toggle() {
        config.enabled.toggle()
        if save("enabled", config.enabled) { configStamp = mtime(options.config) }     // our own edit: nothing to reload
        log(config.enabled ? "switched on" : "switched off")
        statusMenu.refresh()
        lastPoll = 0                                    // back on: look for sessions now, not in a moment
        step()
    }

    /// The menu's "Tracking" list: every session that has a hole, and where the hole is.
    func trackedLines() -> [TrackedLine] {
        store.sessions.values.filter { $0.goneAt == nil && $0.frame != nil }.sorted { $0.appearedAt < $1.appearedAt }.map { s in
            let fill = Int((Double(s.frame?.fill ?? 0) / 250 * 100).rounded())
            let down = config.surface == "display" && s.slot & 2 == 2
            let corner = (down ? "bottom " : "top ") + (s.slot & 1 == 1 ? "left" : "right")
            let one = store.onlyInView
            var name = s.label
            // The folder too, unless the title already says it.
            if let folder = s.name?.folder, !name.localizedCaseInsensitiveContains(folder) { name += " (\(folder))" }
            return TrackedLine(id: s.id, name: name, detail: "\(fill)% of context" + (one ? (s.shown ? " · in view" : "") : " · " + corner),
                               shown: one && s.shown, canOpen: s.transcript != nil)
        }
    }

    /// Set one key in overlay.json, leaving the others as they are.
    @discardableResult
    func save(_ key: String, _ value: Any) -> Bool {
        var json = readJSON(options.config) ?? [:]
        json[key] = value
        guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) else { return false }
        let url = URL(fileURLWithPath: options.config)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? data.write(to: url, options: .atomic)) != nil { return true }
        log("could not save \(key) to \(options.config)")
        return false
    }

    // ----------------------------------------------------------------- look --

    /// "look" in overlay.json: a preset's name, or [name, name, fraction] for a blend.
    func position(of saved: Any) -> Double? {
        func index(_ name: Any?) -> Int? { (name as? String).flatMap { n in looks.firstIndex { $0.name == n } } }
        if let i = index(saved) { return Double(i) }
        if let a = saved as? [Any], a.count == 3, let i = index(a[0]), let j = index(a[1]), j == i + 1,
           let f = (a[2] as? NSNumber)?.doubleValue { return Double(i) + min(max(f, 0), 1) }
        return nil
    }

    /// The knob moved. Show it at once; write it down when it is let go.
    func setLook(_ value: Double, finished: Bool) {
        lookAt = min(max(value, 0), Double(max(looks.count - 1, 0)))
        scene.update { $0.look = Looks.blend(self.looks, at: self.lookAt) }
        guard finished else { return }
        let lo = Int(lookAt.rounded(.down)), f = lookAt - Double(lo)
        let look: Any = f < 0.005 || lo + 1 >= looks.count ? looks[lo].name
            : [looks[lo].name, looks[lo + 1].name, (f * 100).rounded() / 100] as [Any]
        if save("look", look) {
            configStamp = mtime(options.config)         // our own edit: nothing to reload
            debug("look: \(KnobSpec(title: "", labels: looks.map { $0.name }, value: lookAt).caption)")
        }
    }

    // -------------------------------------------------------------- surface --

    static func id(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    /// Where the hole should live right now: a screen, and a rectangle on it in that
    /// display's pixels with y running down. nil means it should not be showing.
    func surface() -> (screen: NSScreen, rect: CGRect)? {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: config.app).map { $0.processIdentifier })
        if config.onlyWhenActive {
            guard let front = NSWorkspace.shared.frontmostApplication, pids.contains(front.processIdentifier) else { return nil }
        }
        // The app's frontmost ordinary window (the list comes front to back).
        var bounds: CGRect?
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? Int32, pids.contains(pid),
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let ww = b["Width"], let hh = b["Height"], ww >= 400, hh >= 300 else { continue }
            bounds = CGRect(x: x, y: y, width: ww, height: hh)
            break
        }
        if config.surface == "window", bounds == nil { return nil }
        let screen = NSScreen.screens.first { s in bounds.map { CGDisplayBounds(Self.id(of: s)).contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false }
            ?? NSScreen.screens.first
        guard let screen else { return nil }
        let display = CGDisplayBounds(Self.id(of: screen)), scale = screen.backingScaleFactor
        let whole = CGRect(x: 0, y: 0, width: display.width * scale, height: display.height * scale)
        guard config.surface == "window", let b = bounds else { return (screen, whole) }
        let rect = CGRect(x: (b.minX - display.minX) * scale, y: (b.minY - display.minY) * scale,
                          width: b.width * scale, height: b.height * scale).intersection(whole)
        // A window that is mostly off this screen (parked in Stage Manager's strip, say) is not one to draw in.
        guard rect.width >= 400 * scale, rect.height >= 300 * scale, rect.width * rect.height >= 0.6 * b.width * b.height * scale * scale else { return nil }
        return (screen, rect)
    }

    /// Cover the screen with the transparent window and start capturing it. The
    /// window and its GL layer are built at their final size and rebuilt only when
    /// the screen changes: a CAOpenGLLayer that is resized after creation keeps
    /// drawing at its first size, stretched.
    func show(on screen: NSScreen) {
        let id = Self.id(of: screen)
        let scale = screen.backingScaleFactor
        let pw = Int((screen.frame.width * scale).rounded()), ph = Int((screen.frame.height * scale).rounded())
        let same = window != nil && id == displayID && window?.frame == screen.frame && pixelWidth == pw && pixelHeight == ph
        if visible && same { return }
        if !same {
            capture.stop()
            window?.orderOut(nil)
            let size = CGRect(origin: .zero, size: screen.frame.size)
            let l = HoleLayer(scene: scene, capture: capture)
            l.log = { [weak self] s in DispatchQueue.main.async { self?.debug(s) } }
            l.debugTint = FileManager.default.fileExists(atPath: store.stateDir + "/overlay-debug")
            l.contentsScale = scale
            l.frame = size
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true                 // every click and scroll goes to whatever is underneath
            w.level = .screenSaver                      // above everything, so nothing sits on top of a bent copy of itself
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            w.isReleasedWhenClosed = false
            let view = NSView(frame: size)
            view.layer = l                              // layer-hosting
            view.wantsLayer = true
            w.contentView = view
            w.setFrame(screen.frame, display: false)
            window = w; layer = l
            displayID = id; pixelWidth = pw; pixelHeight = ph
            lastFrames = 0
            loadShader()
            debug("on display \(id), \(pw) x \(ph) px")
        }
        visible = true
        revealPending = true
        window?.alphaValue = 0                          // stays invisible until the capture delivers a frame
        window?.orderFrontRegardless()
        if options.verbose, let w = window {
            // What a mouse-down in the middle of the screen would land on. Not this window, if it is click-through.
            let hit = NSWindow.windowNumber(at: NSPoint(x: screen.frame.midX, y: screen.frame.midY), belowWindowWithWindowNumber: 0)
            debug(hit == w.windowNumber ? "WARNING: the overlay window is taking clicks" : "showing; clicks pass through to the window underneath")
        }
        startCapture()
    }

    func startCapture() {
        guard visible, let window, displayID != 0 else { return }
        captureRetryAt = .greatestFiniteMagnitude       // set again by onStop if this attempt fails
        capture.start(displayID: displayID, excluding: CGWindowID(window.windowNumber),
                      pixelWidth: pixelWidth, pixelHeight: pixelHeight)
    }

    /// Gone at once, and not recording the screen while gone. The window and its
    /// compiled shader are kept, so coming back costs only the capture start.
    func hide() {
        visible = false
        revealPending = false
        legend.hide()
        capture.stop()
        captureRetryAt = 0
        window?.alphaValue = 0
        window?.orderOut(nil)
        debug("hidden, capture stopped")
    }
}

setvbuf(stdout, nil, _IOLBF, 0)

// --wire: frames (a JSON list, as the bridge stores them) on stdin, the bytes this
// helper would hand the shader on stdout. tests/test_overlay.py holds it to the bridge.
if CommandLine.arguments.contains("--wire") {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let frames = (try? JSONSerialization.jsonObject(with: input)) as? [[String: Any]] ?? []
    let out: [[String: Any]] = frames.map { j in
        guard let f = Frame(json: j) else { return [:] }
        return ["cursor": Wire.cursorBytes(f), "palette": Wire.paletteBytes(f).map { [$0.slot] + $0.bytes }]
    }
    FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: out))
    exit(0)
}

// --titles <records folder> <session id>...: the names the menu and the legend would
// show for those sessions, and the id of the session in view, as JSON. tests/test_overlay.py runs it on made-up records.
if let at = CommandLine.arguments.firstIndex(of: "--titles"), at + 1 < CommandLine.arguments.count {
    let ids = Set(CommandLine.arguments[(at + 2)...].map { $0.lowercased() })
    let found = SessionTitles(root: CommandLine.arguments[at + 1]).lookup(ids)
    let names = found.names.mapValues { ["title": $0.title, "folder": $0.folder ?? NSNull()] as [String: Any] }
    let out: [String: Any] = ["names": names, "focused": found.focused ?? NSNull()]
    FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate(options: Options.parse(CommandLine.arguments))
app.delegate = delegate
app.setActivationPolicy(.accessory)
signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)
let quitters = [SIGTERM, SIGINT].map { sig -> DispatchSourceSignal in
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    src.setEventHandler { NSApp.terminate(nil) }
    src.resume()
    return src
}
app.run()
