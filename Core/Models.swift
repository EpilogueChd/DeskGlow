import Foundation

struct Preset: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var brightness: Double   // 0...100
    var contrast: Double
    var color: ColorSettings

    static let defaults = [
        Preset(name: "Day", brightness: 70, contrast: 70, color: .neutral),
        Preset(name: "Night", brightness: 15, contrast: 65, color: ColorSettings(dimming: 0.15, kelvin: 3800)),
        Preset(name: "Movie", brightness: 45, contrast: 75, color: ColorSettings(gamma: 0.95)),
        Preset(name: "Work", brightness: 40, contrast: 70, color: ColorSettings(kelvin: 5800)),
    ]
}

struct Schedule: Codable, Equatable, Identifiable {
    var id = UUID()
    var minute: Int          // minutes after midnight
    var presetID: UUID
    var enabled = true

    /// The schedule in force now: the latest one passed today, or else yesterday's last.
    static func active(_ all: [Schedule], at minute: Int) -> Schedule? {
        let on = all.filter { $0.enabled }.sorted { $0.minute < $1.minute }
        return on.last { $0.minute <= minute } ?? on.last
    }
}

struct ModeKey: Codable, Hashable {
    var width: Int, height: Int
    var pixelWidth: Int, pixelHeight: Int
    var hz: Double
    var isHiDPI: Bool { pixelWidth > width }
    var title: String {
        "\(width) × \(height)" + (hz > 0 ? " · \(Int(hz.rounded())) Hz" : "") + (isHiDPI ? " · HiDPI" : "")
    }
}

/// Remembered per monitor, keyed by its display UUID.
struct DisplayState: Codable, Equatable {
    var brightness: Double?
    var contrast: Double?
    var volume: Double?
    var color = ColorSettings.neutral
    var lgInputMethod = true
    var protectedMode: ModeKey?
    var protectedX: Int?
    var protectedY: Int?
    var sdrProfile: String?
    var hdrProfile: String?
    var favorites: [ModeKey] = []
}

struct AudioSettings: Codable, Equatable {
    var software = false
    var volume = 60.0        // 0...100
    var balance = 0.0        // -1...1
    var bass = 0.0           // dB
    var treble = 0.0         // dB
}

struct VirtualScreen: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var width: Int, height: Int
    var hz: Double
    var hiDPI: Bool
    var isValid: Bool {
        let k = hiDPI ? 2 : 1
        return (640...7680).contains(width * k) && (480...4320).contains(height * k) && (24...240).contains(hz)
    }
}

enum DisplayEvent: String, Codable, CaseIterable, Identifiable {
    case connect, disconnect, sleep, wake
    var id: String { rawValue }
}

struct AppSettings: Codable {
    var displays: [String: DisplayState] = [:]
    var presets = Preset.defaults
    var schedules: [Schedule] = []
    var schedulesOn = false
    var syncAll = false
    var protectLayout = false
    var mediaKeys = false
    var restoreOnLaunch = true
    var audio = AudioSettings()
    var virtualScreens: [VirtualScreen] = []
    var commands: [String: String] = [:]
}

enum Scaling {
    /// "Looks like" sizes for sharper text, keeping the monitor's shape. Largest first.
    static func sizes(nativeWidth w: Int, nativeHeight h: Int) -> [(width: Int, height: Int)] {
        guard w > 0, h > 0 else { return [] }
        return [1.0, 0.9, 0.8, 0.75, 0.6667, 0.5].map { f in
            let width = Int((Double(w) * f / 8).rounded()) * 8
            let height = Int((Double(width) * Double(h) / Double(w) / 2).rounded()) * 2
            return (width, height)
        }
    }
}
