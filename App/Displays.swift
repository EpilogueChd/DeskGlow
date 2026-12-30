import Cocoa

struct Display: Identifiable, Equatable {
    let id: CGDirectDisplayID
    let uuid: String
    let name: String
    let isVirtual: Bool
    let isBuiltin: Bool
}

struct DisplayMode: Identifiable {
    let mode: CGDisplayMode
    let key: ModeKey
    var id: ModeKey { key }
}

enum Displays {
    static func online() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    static func uuid(_ id: CGDirectDisplayID) -> String { DGDisplayUUID(id) ?? "display-\(id)" }

    @MainActor static func screen(_ id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
    }

    static func modes(_ id: CGDirectDisplayID) -> [DisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
        guard let all = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] else { return [] }
        var seen = Set<ModeKey>()
        return all.filter { $0.isUsableForDesktopGUI() }
            .map { DisplayMode(mode: $0, key: key($0)) }
            .filter { seen.insert($0.key).inserted }
            .sorted { ($0.key.width, $0.key.height, $0.key.hz, $0.key.pixelWidth) > ($1.key.width, $1.key.height, $1.key.hz, $1.key.pixelWidth) }
    }

    static func key(_ m: CGDisplayMode) -> ModeKey {
        ModeKey(width: m.width, height: m.height, pixelWidth: m.pixelWidth, pixelHeight: m.pixelHeight, hz: m.refreshRate)
    }

    static func current(_ id: CGDirectDisplayID) -> ModeKey? { CGDisplayCopyDisplayMode(id).map(key) }

    static func configure(_ option: CGConfigureOption, _ body: (CGDisplayConfigRef?) -> CGError) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return false }
        guard body(config) == .success else { CGCancelDisplayConfiguration(config); return false }
        return CGCompleteDisplayConfiguration(config, option) == .success
    }

    static func setMode(_ id: CGDirectDisplayID, _ key: ModeKey, permanent: Bool) -> Bool {
        guard let mode = modes(id).first(where: { $0.key == key })?.mode else { return false }
        return configure(permanent ? .permanently : .forSession) { CGConfigureDisplayWithDisplayMode($0, id, mode, nil) }
    }

    /// Shows `source` on `id`. Passing nil stops mirroring.
    static func mirror(_ id: CGDirectDisplayID, of source: CGDirectDisplayID?) -> Bool {
        configure(.forAppOnly) { CGConfigureDisplayMirrorOfDisplay($0, id, source ?? kCGNullDirectDisplay) }
    }

    static func setOrigin(_ id: CGDirectDisplayID, x: Int, y: Int) -> Bool {
        configure(.permanently) { CGConfigureDisplayOrigin($0, id, Int32(x), Int32(y)) }
    }

    static func profiles() -> [URL] {
        let folders = ["/Library/ColorSync/Profiles", "/System/Library/ColorSync/Profiles",
                       NSHomeDirectory() + "/Library/ColorSync/Profiles"]
        return folders.flatMap { folder -> [URL] in
            let names = (try? FileManager.default.subpathsOfDirectory(atPath: folder)) ?? []
            return names.filter { $0.hasSuffix(".icc") || $0.hasSuffix(".icm") }.map { URL(fileURLWithPath: folder + "/" + $0) }
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
