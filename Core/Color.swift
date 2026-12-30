import Foundation

/// Picture adjustments the Mac applies itself, on top of the monitor's own settings.
struct ColorSettings: Codable, Equatable {
    var dimming = 0.0        // 0 none ... 1 darkest
    var kelvin = 6500.0      // 6500 neutral, lower is warmer
    var gamma = 1.0          // above 1 lightens midtones
    var red = 1.0, green = 1.0, blue = 1.0
    var boost = 1.0          // HDR boost; above 1 only when the display has headroom
    static let neutral = ColorSettings()
}

enum ColorMath {
    /// Never fully black, so the menu always stays visible.
    static let minimumLevel = 0.08

    /// Approximate white-point multipliers (Tanner Helland's fit), normalised so 6500 K changes nothing.
    static func whitePoint(kelvin: Double) -> (r: Double, g: Double, b: Double) {
        func raw(_ k: Double) -> (Double, Double, Double) {
            let t = k / 100
            let r = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
            let g = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
            let b = t >= 66 ? 255 : (t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307)
            func c(_ v: Double) -> Double { min(max(v, 0), 255) / 255 }
            return (c(r), c(g), c(b))
        }
        let a = raw(min(max(kelvin, 2000), 9000)), n = raw(6500)
        let v = (a.0 / n.0, a.1 / n.1, a.2 / n.2)
        let top = max(v.0, v.1, v.2)
        return (v.0 / top, v.1 / top, v.2 / top)
    }

    static func tables(_ s: ColorSettings, size: Int = 256) -> (r: [Float], g: [Float], b: [Float]) {
        let wp = whitePoint(kelvin: s.kelvin)
        let level = 1 - min(max(s.dimming, 0), 1) * (1 - minimumLevel)
        let ceiling = max(1, s.boost)
        func channel(_ gain: Double) -> [Float] {
            (0..<size).map { i in
                let x = pow(Double(i) / Double(size - 1), 1 / min(max(s.gamma, 0.4), 2.5))
                return Float(min(max(x * gain * level * ceiling, 0), ceiling))
            }
        }
        return (channel(wp.r * s.red), channel(wp.g * s.green), channel(wp.b * s.blue))
    }
}

/// A 3D colour table read from an Adobe .cube file.
struct CubeLUT {
    let size: Int
    let rgba: [Float]

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    init(text: String) throws {
        var n = 0
        var out: [Float] = []
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }).enumerated() {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = parts.first, !first.hasPrefix("#") else { continue }
            if first == "LUT_3D_SIZE" {
                guard parts.count == 2, let v = Int(parts[1]), (2...64).contains(v) else { throw Failure(message: "The table size must be between 2 and 64.") }
                n = v
            } else if first == "LUT_1D_SIZE" {
                throw Failure(message: "This is a 1D table. DeskGlow needs a 3D .cube file.")
            } else if first == "DOMAIN_MIN" || first == "DOMAIN_MAX" {
                let want: Float = first == "DOMAIN_MIN" ? 0 : 1
                guard parts.count == 4, parts.dropFirst().allSatisfy({ Float($0) == want }) else { throw Failure(message: "Only tables with a 0 to 1 range are supported.") }
            } else if let r = Float(first) {
                guard parts.count == 3, let g = Float(parts[1]), let b = Float(parts[2]), r.isFinite, g.isFinite, b.isFinite else { throw Failure(message: "Line \(index + 1) is not a valid colour.") }
                out += [r, g, b, 1]
            }
        }
        guard n > 0, out.count == n * n * n * 4 else { throw Failure(message: "The file is incomplete or is not a 3D .cube table.") }
        size = n
        rgba = out
    }
}
