import AppKit
import SwiftUI

/// The hover legend for the overlay's holes: the same panel the Ghostty helper shows
/// (Panel.swift is shared with legend/), filled from the same state file. Hold the
/// pointer on a hole and it appears beside the pointer and stays put, so the pointer
/// can travel onto it; one click opens Tokenograph for that session.
///
/// The Ghostty helper has to reconstruct where the hole is from outside. Here the
/// overlay drew the hole itself, so it simply knows.
final class HoverLegend {
    private let panel: LegendPanel
    private var hoverSince: Double?
    private var lastHover = 0.0
    private var shown: String?                 // the session the visible panel is about
    private var openingUntil = 0.0
    var onOpen: ((String) -> Void)?
    var onKnob: ((Double, Bool) -> Void)?
    /// The look knob to show under the read-outs, if any. Set before each update.
    var knob: KnobSpec?

    init(above level: NSWindow.Level) {
        panel = LegendPanel(level: NSWindow.Level(rawValue: level.rawValue + 1))
        panel.onClick = { [weak self] in
            guard let self, let id = self.shown else { return }
            self.openingUntil = CACurrentMediaTime() + 2.5
            self.onOpen?(id)
        }
        panel.onKnob = { [weak self] value, finished in
            self?.knob?.value = value
            self?.onKnob?(value, finished)
        }
    }

    func hide() { panel.hide(); shown = nil; hoverSince = nil }

    /// --knob-test: turn the knob a quarter turn anticlockwise with made-up mouse
    /// events sent through the panel's window, so they take the same route real ones
    /// do (hit-testing included). Returns what was hit and the value it ended on.
    func turnKnobForTest() -> String {
        let knob = panel.model.knob
        guard panel.isVisible, let window = knob.window else { return "the panel is not up" }
        let c = knob.convert(NSPoint(x: knob.bounds.midX, y: knob.bounds.midY), to: nil)
        func at(_ degrees: Double) -> NSPoint { NSPoint(x: c.x + 20 * cos(degrees * .pi / 180), y: c.y + 20 * sin(degrees * .pi / 180)) }
        func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        let hit = window.contentView?.hitTest(at(90)).map { String(describing: type(of: $0)) } ?? "nothing"
        let before = knob.value
        if let e = event(.leftMouseDown, at(90)) { window.sendEvent(e) }
        for step in 1...9 { if let e = event(.leftMouseDragged, at(90 + Double(step) * 10)) { window.sendEvent(e) } }
        if let e = event(.leftMouseUp, at(180)) { window.sendEvent(e) }
        return "a click on the knob lands on \(hit); a quarter turn back took it from \(before) to \(knob.value)"
    }

    /// Call often. `spots` are the holes on `screen`, in its pixels with y running down.
    func update(spots: [(id: String, spot: HoleSpot)], sessions: [String: Session], screen: NSScreen, now: Double, force: Bool = false) {
        let mouse = NSEvent.mouseLocation
        let scale = Double(screen.backingScaleFactor)
        let px = (Double(mouse.x) - Double(screen.frame.minX)) * scale, py = (Double(screen.frame.maxY) - Double(mouse.y)) * scale
        // The pointer is on the legend itself, or turning its knob (which can carry the
        // pointer well off the panel): hold it open.
        if panel.isVisible, panel.isInteracting || panel.frame.insetBy(dx: -8, dy: -8).contains(mouse),
           let id = shown, let s = sessions[id] {
            lastHover = now
            panel.show(at: mouse, content: content(for: s, now: now))
            return
        }
        let hit = spots.first { hypot(px - $0.spot.x, py - $0.spot.y) <= max($0.spot.radius * 1.9, 30 * scale) } ?? (force ? spots.first : nil)
        guard let hit, let s = sessions[hit.id] else {
            hoverSince = nil
            if now - lastHover > 0.6 { panel.hide(); shown = nil }
            return
        }
        lastHover = now
        if hoverSince == nil { hoverSince = now }
        if panel.isVisible || force || now - hoverSince! >= 0.25 {            // a tooltip's short dwell
            shown = hit.id
            var at = mouse
            if force {                                                       // --legend-test: beside the hole, pointer or no pointer
                at = NSPoint(x: Double(screen.frame.minX) + (hit.spot.x - hit.spot.radius * 2) / scale,
                             y: Double(screen.frame.maxY) - (hit.spot.y + hit.spot.radius * 2) / scale)
            }
            panel.show(at: at, content: content(for: s, now: now))
        }
    }

    // Wording and colours as in legend/Sources/BlackholeLegend/main.swift (legendContent).
    private func content(for s: Session, now: Double) -> LegendContent {
        let f = s.frame ?? Frame()
        let fill = Double(f.fill) / 250, burn = Double(f.burn) / 255, heat = Double(f.heat) / 255
        let hasTranscript = s.transcript != nil
        let action = !hasTranscript ? "" : now < openingUntil ? "Opening Tokenograph…" : "Click to open in Tokenograph"
        let speed: String
        if (s.info["working"] as? Bool) == false || (s.info.isEmpty && f.burn == 0) { speed = "idle" }
        else if let t = (s.info["tok_s"] as? NSNumber)?.doubleValue { speed = "\(Int(t.rounded())) tok/s" }
        else { speed = "\(Int((burn * 100).rounded()))%" }

        let warm = max(0, min(1, (1 - heat) * 1.6))                           // the same white-to-amber swing the disk makes
        let heatTint = Color(red: 1, green: 1 - 0.35 * warm, blue: 1 - 0.75 * warm)

        var flare = "none yet"
        if let last = s.info["last_flare"] as? [String: Any], let kind = (last["kind"] as? NSNumber)?.intValue,
           let at = (last["t0"] as? NSNumber)?.doubleValue {
            let seconds = Date().timeIntervalSince1970 - at
            let ago = seconds < 90 ? "\(Int(max(seconds, 0)))s ago" : seconds < 5400 ? "\(Int(seconds / 60))m ago" : "\(Int(seconds / 3600))h ago"
            flare = (kind == 2 ? "compaction" : "cache rebuild") + " · " + ago
        }
        var footer = ""
        if let seen = s.info["seen"] as? [NSNumber], seen.count == 2 {
            let r = seen[0].intValue, c = seen[1].intValue
            footer = "This session: \(r) cache rebuild\(r == 1 ? "" : "s") · \(c) compaction\(c == 1 ? "" : "s")"
        }
        return LegendContent(title: s.label, subtitle: s.name?.folder ?? "", rows: [
            LegendRow(symbol: "circle.circle", measure: "Context window", cue: "Size of the hole",
                      value: "\(Int((fill * 100).rounded()))%"),
            LegendRow(symbol: "sun.max", measure: "Output speed", cue: "Brightness and spin of the disk", value: speed),
            LegendRow(symbol: "thermometer.medium", measure: "Cache health", cue: "Disk colour: white healthy, amber lost",
                      value: "\(Int((heat * 100).rounded()))%", tint: heatTint),
            LegendRow(symbol: "sparkle", measure: "Flares", cue: "Ring through the disk", value: flare),
        ], footer: footer, action: action, knob: knob)
    }
}
