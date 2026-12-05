import Foundation
import QuartzCore

/// Everything the renderer needs to draw one session's hole.
struct HoleState {
    var id: String
    var slot: Int                 // which screen corner is "home" (see flip)
    var t0: Double                // host time at which this hole's shader clock read `phase`
    var phase: Double
    var cursor = RGB(0, 0, 0)     // iCurrentCursorColor
    var prevCursor = RGB(0, 0, 0) // iPreviousCursorColor
    var changedAt = 0.0           // host time of the last cursor-colour change
    var fillCur = 0.0             // 0..1
    var fillPrev = 0.0
    var palette: [(slot: Int, rgb: RGB)] = []
    var appearedAt = 0.0
    var goneAt: Double? = nil

}

/// What the renderer reads each frame.
struct SceneState {
    var holes: [HoleState] = []
    var tunables = Tunables.parse("")
    /// The rectangle the hole lives in, in display pixels with y running down: the
    /// Claude window, or the whole display. The shader treats it as Ghostty treats a
    /// terminal surface: sizes and the roam box are fractions of it, and nothing
    /// outside it is touched.
    var surface = CGRect.zero
    var lensReach = 7.0           // the shader's own lensing window is exp(-(r / 7 rh)^2)
    var mirrorDown = false        // let later sessions use the bottom corners too
    var shownAt = 0.0             // host time the overlay last became visible
    var look: [Double] = []       // the disk look the knob is set to: DiskLook's fourteen values
}

/// Shared between the main thread (which edits it) and the render callback.
final class Scene {
    private let lock = NSLock()
    private var state = SceneState()

    func update(_ change: (inout SceneState) -> Void) { lock.lock(); change(&state); lock.unlock() }
    func snapshot() -> SceneState { lock.lock(); defer { lock.unlock() }; return state }
}

/// Where the shader puts a hole at a given moment, worked out on the CPU with the
/// same maths (HoleTracker.swift). The renderer uses it to shade only that part of
/// the screen; the hover legend uses it to know when the pointer is on the hole.
struct HoleSpot {
    var x: Double, y: Double          // centre, display pixels, y down
    var radius: Double                // shadow radius, pixels
    var radiusMax: Double             // the larger of the radii the hole is gliding between
    var flipX: Bool, flipY: Bool
    var time: Double, changed: Double // the hole's shader clock now, and at its last update
}

func holeSpot(_ hole: HoleState, _ state: SceneState, now: Double) -> HoleSpot? {
    let s = state.surface, tun = state.tunables
    guard s.width > 1, s.height > 1 else { return nil }
    let t = now - hole.t0 + hole.phase
    let tcc = hole.changedAt - hole.t0 + hole.phase
    let aspect = Double(s.width / s.height)
    let geo = holeGeometry(fill: glidedFill(hole, time: t, changed: tcc, tun), aspect: aspect, time: t, tun)
    let rhMax = max(geo.radius, holeGeometry(fill: max(hole.fillCur, hole.fillPrev), aspect: aspect, time: t, tun).radius)
    // Later sessions mirror the top-right home corner so they do not pile up.
    let flipX = hole.slot & 1 == 1, flipY = state.mirrorDown && hole.slot & 2 == 2
    var cx = geo.center.x * Double(s.width), cy = geo.center.y * Double(s.height)
    if flipX { cx = Double(s.width) - cx }
    if flipY { cy = Double(s.height) - cy }
    return HoleSpot(x: cx + Double(s.minX), y: cy + Double(s.minY), radius: geo.radius * Double(s.height),
                    radiusMax: rhMax * Double(s.height), flipX: flipX, flipY: flipY, time: t, changed: tcc)
}

func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
    guard b > a else { return x >= b ? 1 : 0 }
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}

/// Port of tokenLevel() in the shader: the fill glides from the previous update's
/// value to the current one after each cursor-colour change.
func glidedFill(_ h: HoleState, time t: Double, changed tcc: Double, _ k: Tunables) -> Double {
    func tun(_ name: String, _ fallback: Double) -> Double { let v = k[name]; return v > 0 ? v : fallback }
    let span = min(max(abs(h.fillCur - h.fillPrev) * tun("TOKEN_GLIDE_RATE", 10), tun("TOKEN_GLIDE_MIN", 0.3)),
                   tun("TOKEN_GLIDE_MAX", 1.5))
    return h.fillPrev + (h.fillCur - h.fillPrev) * smoothstep(0, span, t - tcc)
}
