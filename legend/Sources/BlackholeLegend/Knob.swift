import AppKit
import SwiftUI

/// A rotary control for the legend panel. `value` runs 0 ... labels.count - 1: a
/// whole number sits on a label, anything between is a blend of its two neighbours.
struct KnobSpec: Equatable {
    var title: String
    var labels: [String]
    var value: Double

    var caption: String {
        guard !labels.isEmpty else { return "" }
        let v = min(max(value, 0), Double(labels.count - 1))
        let lo = Int(v.rounded(.down)), f = v - Double(lo)
        if f < 0.005 || lo + 1 >= labels.count { return labels[lo] }
        return "\(labels[lo]) → \(labels[lo + 1])  \(Int((f * 100).rounded()))%"
    }
}

/// The knob itself, an AppKit view so that it can take the mouse inside a panel
/// whose every other pixel is one big click target. Drag around it, or scroll on
/// it. It turns through 270 degrees, with a faint detent at each label.
final class KnobControl: NSView {
    var count = 2 { didSet { if count != oldValue { needsDisplay = true } } }
    var value = 0.0 { didSet { if value != oldValue { needsDisplay = true } } }
    /// (value, finished): finished is false while the knob is still being turned.
    var onChange: ((Double, Bool) -> Void)?
    private(set) var dragging = false
    private var raw = 0.0
    private var lastAngle: Double?
    private var scrollEnd: Timer?
    private static let sweep = 270.0
    private static let amber = NSColor(red: 0.96, green: 0.69, blue: 0.0, alpha: 1)

    override var intrinsicContentSize: NSSize { NSSize(width: 60, height: 60) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var top: Double { Double(max(count - 1, 1)) }

    /// Degrees, anticlockwise from 3 o'clock; nil too near the centre to mean anything.
    private func angle(_ event: NSEvent) -> Double? {
        let p = convert(event.locationInWindow, from: nil)
        let dx = Double(p.x - bounds.midX), dy = Double(p.y - bounds.midY)
        return hypot(dx, dy) < 5 ? nil : atan2(dy, dx) * 180 / .pi
    }

    private func settle(_ v: Double) -> Double { let r = v.rounded(); return abs(v - r) < 0.09 ? r : v }

    private func push(finished: Bool) {
        value = settle(raw)
        onChange?(value, finished)
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        raw = value
        lastAngle = angle(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let a = angle(event) else { return }
        if let last = lastAngle {
            var d = a - last
            if d > 180 { d -= 360 }
            if d < -180 { d += 360 }
            raw = min(max(raw - d / KnobControl.sweep * top, 0), top)        // clockwise turns it up
            push(finished: false)
        }
        lastAngle = a
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
        lastAngle = nil
        push(finished: true)
    }

    override func scrollWheel(with event: NSEvent) {
        let step = event.hasPreciseScrollingDeltas ? Double(event.scrollingDeltaY) * 0.012 : Double(event.scrollingDeltaY) * 0.25
        guard step != 0 else { return }
        if scrollEnd == nil { raw = value }
        dragging = true
        raw = min(max(raw + step, 0), top)
        push(finished: false)
        scrollEnd?.invalidate()
        scrollEnd = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.scrollEnd = nil
            self.dragging = false
            self.push(finished: true)
        }
    }

    private func point(_ degrees: Double, _ r: Double) -> NSPoint {
        let a = degrees * .pi / 180
        return NSPoint(x: Double(bounds.midX) + r * cos(a), y: Double(bounds.midY) + r * sin(a))
    }

    private func degrees(for v: Double) -> Double { 225 - v / top * KnobControl.sweep }

    override func draw(_ dirtyRect: NSRect) {
        let radius = Double(min(bounds.width, bounds.height)) / 2 - 8
        // detents
        for i in 0..<max(count, 1) {
            let on = abs(value - Double(i)) < 0.5
            (on ? KnobControl.amber : NSColor.white.withAlphaComponent(0.32)).setFill()
            let p = point(degrees(for: Double(i)), radius + 5), s = on ? 3.4 : 2.4
            NSBezierPath(ovalIn: NSRect(x: Double(p.x) - s / 2, y: Double(p.y) - s / 2, width: s, height: s)).fill()
        }
        // body
        let body = NSRect(x: Double(bounds.midX) - radius, y: Double(bounds.midY) - radius, width: 2 * radius, height: 2 * radius)
        let disc = NSBezierPath(ovalIn: body)
        NSGradient(starting: NSColor(white: 0.30, alpha: 1), ending: NSColor(white: 0.10, alpha: 1))?.draw(in: disc, angle: -90)
        NSColor.white.withAlphaComponent(dragging ? 0.45 : 0.20).setStroke()
        disc.lineWidth = 1
        disc.stroke()
        // pointer
        let line = NSBezierPath()
        line.move(to: point(degrees(for: value), radius * 0.38))
        line.line(to: point(degrees(for: value), radius * 0.86))
        line.lineWidth = 2.6
        line.lineCapStyle = .round
        KnobControl.amber.setStroke()
        line.stroke()
    }
}

/// Puts the panel's one KnobControl into the SwiftUI layout.
struct KnobHost: NSViewRepresentable {
    let control: KnobControl
    let spec: KnobSpec

    func makeNSView(context: Context) -> KnobControl { control }

    func updateNSView(_ view: KnobControl, context: Context) {
        view.count = spec.labels.count
        if !view.dragging { view.value = spec.value }
    }
}
