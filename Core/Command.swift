import Foundation

/// Commands accepted from deskglow:// links, so Shortcuts and scripts can drive the app.
/// Anything on the Mac can open a link, so nothing here can blank or disconnect a screen.
enum Command: Equatable {
    case brightness(Double, relative: Bool)
    case contrast(Double, relative: Bool)
    case volume(Double, relative: Bool)
    case dimming(Double)
    case warmth(Double)
    case preset(String)
    case muteToggle

    static func parse(_ url: URL) -> [Command] {
        guard url.scheme?.lowercased() == "deskglow", let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [] }
        if c.host == "mute" { return [.muteToggle] }
        guard c.host == "set" else { return [] }
        return (c.queryItems ?? []).compactMap { item in
            guard let text = item.value?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
            if item.name == "preset" { return .preset(text) }
            guard let v = Double(text), v.isFinite else { return nil }
            let relative = text.hasPrefix("+") || text.hasPrefix("-")
            let n = relative ? min(max(v, -100), 100) : min(max(v, 0), 100)
            switch item.name {
            case "brightness": return .brightness(n, relative: relative)
            case "contrast": return .contrast(n, relative: relative)
            case "volume": return .volume(n, relative: relative)
            case "dimming": return relative ? nil : .dimming(n / 100)
            case "warmth": return relative ? nil : .warmth(min(max(v, 2000), 9000))
            default: return nil
            }
        }
    }
}
