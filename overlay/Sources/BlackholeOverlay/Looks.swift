import Foundation

/// A disk "look": the fourteen numbers the shader bundles as DiskLook, in its order.
struct Look {
    var name: String
    var values: [Double]
}

/// The looks the knob turns through. These are the upstream tuner's presets
/// (ParamSpec.swift in ghostty-blackhole), the same rows the shader's demo mode
/// tours as DEMO_TOUR, plus Zen, which the tour leaves out. A preset that names
/// only some values is filled in from Inferno, as the tour does.
///
/// Ordered from nothing at all to the most violent, so that turning the knob up
/// means more black hole, and the blend between neighbours is a sensible one.
enum Looks {
    /// DiskLook's fields, as the shader's tunables.
    static let fields = ["DISK_TEMP", "DISK_INCL", "DISK_ROLL", "DISK_INNER", "DISK_OUTER", "DISK_OPACITY", "DOPPLER_MIX",
                         "DISK_BEAM", "DISK_GAIN", "DISK_CONTRAST", "DISK_WIND", "DISK_SPEED", "EXPOSURE", "STAR_GAIN"]

    static let presets: [Look] = [
        //                              temp   incl   roll  inner outer  opac  dopp beam gain contr wind speed expo  star
        Look(name: "Pure lens",     values: [ 5500, 1.50,  0.35, 1.8,  8.0, 0.00, 1.00, 2.5, 0.0, 1.6, 7.0, 5.0, 1.00, 0.6]),
        Look(name: "Zen",           values: [ 7000, 1.45,  0.15, 3.5,  7.0, 0.40, 0.50, 2.0, 0.5, 0.3, 3.0, 1.5, 0.70, 0.0]),
        Look(name: "M87* donut",    values: [ 3800, 0.55, -0.30, 2.2,  6.0, 0.45, 0.90, 3.5, 1.6, 0.4, 3.0, 2.5, 1.10, 0.0]),
        Look(name: "Gargantua",     values: [ 4500, 1.52,  0.10, 2.2,  7.0, 0.85, 0.35, 2.0, 1.4, 0.5, 7.0, 5.0, 1.20, 0.0]),
        Look(name: "Inferno",       values: [ 5500, 1.50,  0.35, 1.8,  8.0, 0.90, 0.60, 2.5, 2.2, 1.6, 7.0, 5.0, 1.40, 0.0]),
        Look(name: "Face-on ember", values: [ 6500, 0.30,  0.00, 3.0, 10.0, 0.50, 0.80, 2.5, 1.0, 1.1, 7.0, 5.0, 1.00, 0.0]),
        Look(name: "Quasar",        values: [15000, 1.30,  0.35, 3.0, 14.0, 0.35, 1.00, 4.0, 1.2, 1.3, 8.0, 5.0, 0.80, 0.0]),
        Look(name: "Blazar",        values: [18000, 1.05,  0.55, 3.0, 16.0, 0.30, 1.00, 5.0, 1.0, 1.5, 9.0, 6.0, 0.75, 0.0]),
    ]

    /// The look the shader file itself is set to (what Ghostty shows).
    static func fromShader(_ t: Tunables) -> [Double] { fields.map { t[$0] } }

    /// The presets, with the shader file's own look first when it is none of them.
    static func available(shader: [Double]) -> (looks: [Look], shaderIndex: Int) {
        if let i = presets.firstIndex(where: { same($0.values, shader) }) { return (presets, i) }
        return ([Look(name: "As tuned", values: shader)] + presets, 0)
    }

    static func same(_ a: [Double], _ b: [Double]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= 0.001 * max(1, abs($0)) }
    }

    /// The look at a knob position: a preset on a whole number, a mix of two between.
    static func blend(_ looks: [Look], at position: Double) -> [Double] {
        guard let last = looks.last else { return [] }
        let v = min(max(position, 0), Double(looks.count - 1))
        let lo = Int(v.rounded(.down)), f = v - Double(lo)
        guard lo + 1 < looks.count, f > 0 else { return lo < looks.count ? looks[lo].values : last.values }
        return zip(looks[lo].values, looks[lo + 1].values).map { $0 + ($1 - $0) * f }
    }
}
