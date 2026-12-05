import Foundation

typealias RGB = SIMD3<Float>

/// One instrument frame, as the bridge stores it under "frame" in a session's
/// state file (~/.cache/blackhole-instrument/<session>.json).
struct Frame: Equatable {
    var fill = 0          // 0..250
    var burn = 0, heat = 255, burnFrom = 0, heatFrom = 255
    var kind = 0, mag = 0, ageHalf = 0, tick = 0

    init() {}

    init?(json: [String: Any]) {
        func i(_ k: String) -> Int? { (json[k] as? NSNumber)?.intValue }
        guard let fill = i("fill"), let burn = i("burn"), let heat = i("heat") else { return nil }
        self.fill = fill; self.burn = burn; self.heat = heat
        burnFrom = i("burn_from") ?? burn
        heatFrom = i("heat_from") ?? heat
        kind = i("kind") ?? 0; mag = i("mag") ?? 0; ageHalf = i("age_half") ?? 0; tick = i("tick") ?? 0
    }
}

/// Port of the wire format in blackhole_instrument.py (cursor_rgb, pack_instrument,
/// palette_colors). In Ghostty these bytes travel as OSC 12 / OSC 4; here they go
/// straight into the shader's iCurrentCursorColor and iPalette. The Python side is
/// pinned by tests/test_bridge.py; keep the two in step.
enum Wire {
    static let paletteSlots = [58, 94, 100, 142]
    static let checkSalt = 0xB5

    static func xtermRGB(_ index: Int) -> [Int] {
        if (16...231).contains(index) {
            let i = index - 16
            return [i / 36, (i / 6) % 6, i % 6].map { $0 == 0 ? 0 : 55 + 40 * $0 }
        }
        let g = 8 + 10 * (index - 232)
        return [g, g, g]
    }

    static func nibbles(_ f: Frame) -> [Int] {
        let flare = ((f.kind & 3) << 6) | ((f.mag & 3) << 4) | (f.ageHalf & 0xF)
        let check = f.burn ^ f.burnFrom ^ f.heat ^ f.heatFrom ^ flare ^ checkSalt
        var out: [Int] = []
        for byte in [f.burn, f.burnFrom, f.heat, f.heatFrom, flare, check] {
            out += [(byte >> 4) & 0xF, byte & 0xF]
        }
        return out
    }

    static func cursorBytes(_ f: Frame) -> [Int] {
        let hi = f.fill >> 4, lo = f.fill & 0xF
        return [0xF0 | (hi ^ lo ^ 0x5), 0xB0 | hi, ((f.tick & 1) << 4) | lo]
    }

    static func cursor(_ f: Frame) -> RGB { rgb(cursorBytes(f)) }

    static func paletteBytes(_ f: Frame) -> [(slot: Int, bytes: [Int])] {
        let n = nibbles(f)
        return paletteSlots.enumerated().map { (k, slot) in
            let base = xtermRGB(slot)
            return (slot, (0..<3).map { (base[$0] & 0xF0) | n[3 * k + $0] })
        }
    }

    static func palette(_ f: Frame) -> [(slot: Int, rgb: RGB)] { paletteBytes(f).map { ($0.slot, rgb($0.bytes)) } }

    private static func rgb(_ b: [Int]) -> RGB { RGB(Float(b[0]), Float(b[1]), Float(b[2])) / 255.0 }
}
