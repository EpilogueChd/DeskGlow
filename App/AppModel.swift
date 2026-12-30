import SwiftUI
import CoreAudio
import ServiceManagement

private func displaysChanged(_ id: CGDirectDisplayID, _ flags: CGDisplayChangeSummaryFlags, _ info: UnsafeMutableRawPointer?) {
    guard !flags.contains(.beginConfigurationFlag) else { return }
    DispatchQueue.main.async { AppModel.shared.scheduleRefresh() }
}

@MainActor final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var settings = AppSettings() { didSet { scheduleSave() } }
    @Published private(set) var displays: [Display] = []
    @Published var selectedID: CGDirectDisplayID = 0
    @Published private(set) var replies: [CGDirectDisplayID: [VCP: DDCReply]] = [:]
    @Published private(set) var disconnected: [Display] = []
    @Published private(set) var sharpText: String?
    @Published private(set) var activeVirtual: Set<UUID> = []
    @Published private(set) var loginItem = false
    @Published var message: String?

    let pip = PIPManager()
    private let monitor = MonitorControl()
    private let audio = DGAudioEngine()
    private let dot = HDRDot()
    private var virtual: [UUID: DGVirtualDisplay] = [:]
    private var sharpDisplay: DGVirtualDisplay?
    private var names: [String: String] = [:]
    private var refreshWork: DispatchWorkItem?
    private var saveWork: DispatchWorkItem?
    private var scheduleInForce: UUID?
    private var muted: Double?
    private var loaded = false
    private var wokeUp = false

    var selected: Display? { displays.first { $0.id == selectedID } }
    private var physical: [Display] { displays.filter { !$0.isVirtual && !$0.isBuiltin } }

    // MARK: Start and stop

    func start() {
        load()
        CGDisplayRegisterReconfigurationCallback(displaysChanged, nil)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async { AppModel.shared.woke() }
        }
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async { AppModel.shared.run(.sleep, "") }
        }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
            DispatchQueue.main.async { AppModel.shared.outputChanged() }
        }
        Hotkeys.install()
        if settings.mediaKeys { _ = MediaKeys.shared.start() }
        if settings.audio.software { setSoftwareAudio(true) }
        loginItem = SMAppService.mainApp.status == .enabled
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            DispatchQueue.main.async { AppModel.shared.checkSchedule() }
        }
        refresh()
    }

    func stop() {
        save()
        audio.stop()
        CGDisplayRestoreColorSyncSettings()
    }

    // MARK: Settings file

    private var file: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DeskGlow")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("settings.json")
    }

    private func load() {
        if let data = try? Data(contentsOf: file) {
            if let s = try? JSONDecoder().decode(AppSettings.self, from: data) {
                settings = s
            } else {
                // Keep an unreadable file instead of overwriting it.
                try? data.write(to: file.deletingLastPathComponent().appendingPathComponent("settings-unreadable.json"))
                message = "Saved settings could not be read, so DeskGlow started fresh. The old file was kept."
            }
        }
        loaded = true
    }

    private func save() {
        guard loaded, let data = try? JSONEncoder().encode(settings) else { return }
        try? data.write(to: file, options: .atomic)
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { DispatchQueue.main.async { AppModel.shared.save() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    // MARK: Display list

    func scheduleRefresh() {
        refreshWork?.cancel()
        let work = DispatchWorkItem { DispatchQueue.main.async { AppModel.shared.refresh() } }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func woke() {
        wokeUp = true
        run(.wake, "")
        scheduleRefresh()
    }

    func refresh() {
        let old = displays
        displays = Displays.online().map { id in
            let uuid = Displays.uuid(id)
            if let n = Displays.screen(id)?.localizedName { names[uuid] = n }
            return Display(id: id, uuid: uuid, name: names[uuid] ?? "Display \(id)", isVirtual: CGDisplayVendorNumber(id) == 0x4447, isBuiltin: CGDisplayIsBuiltin(id) != 0)
        }
        if selected == nil { selectedID = (physical.first ?? displays.first)?.id ?? 0 }

        let before = Set(old.map { $0.uuid }), now = Set(displays.map { $0.uuid })
        for d in displays where !before.contains(d.uuid) && !d.isVirtual { run(.connect, d.name) }
        for d in old where !now.contains(d.uuid) && !d.isVirtual { run(.disconnect, d.name) }

        let returned = before != now || wokeUp
        if returned {
            monitor.reset()
            if settings.protectLayout { restoreLayout() }
            for d in physical { readMonitor(d, restore: settings.restoreOnLaunch) }
        }
        wokeUp = false
        for d in displays { applyColor(d) } // macOS forgets these after any display change
        applyProfiles()
    }

    private func readMonitor(_ d: Display, restore: Bool) {
        monitor.read(d.id, only: physical.count == 1, codes: [.brightness, .contrast, .volume]) { r in
            self.replies[d.id] = r
            var s = self.state(d)
            @MainActor func settle(_ code: VCP, _ saved: Double?) -> Double? {
                guard case .value(let current, let max)? = r[code], max > 0 else { return saved }
                if restore, let saved = saved { self.send(d, code, saved); return saved }
                return Double(current) / Double(max) * 100
            }
            s.brightness = settle(.brightness, s.brightness)
            s.contrast = settle(.contrast, s.contrast)
            s.volume = settle(.volume, s.volume)
            self.settings.displays[d.uuid] = s
        }
    }

    // MARK: Monitor controls

    func state(_ d: Display) -> DisplayState { settings.displays[d.uuid] ?? DisplayState() }

    func update(_ d: Display, _ change: (inout DisplayState) -> Void) {
        var s = state(d)
        change(&s)
        settings.displays[d.uuid] = s
    }

    func answers(_ d: Display, _ code: VCP) -> Bool {
        if case .value? = replies[d.id]?[code] { return true }
        return false
    }

    private func send(_ d: Display, _ code: VCP, _ percent: Double) {
        var top = 100
        if case .value(_, let max)? = replies[d.id]?[code], max > 0 { top = max }
        monitor.write(d.id, only: physical.count == 1, code: code, value: UInt16((min(max(percent, 0), 100) / 100 * Double(top)).rounded()))
    }

    private func targets(_ d: Display) -> [Display] { settings.syncAll ? physical : [d] }

    func setBrightness(_ d: Display, _ v: Double) {
        for t in targets(d) { update(t) { $0.brightness = v }; send(t, .brightness, v) }
    }

    func setContrast(_ d: Display, _ v: Double) {
        for t in targets(d) { update(t) { $0.contrast = v }; send(t, .contrast, v) }
    }

    var volume: Double { settings.audio.software ? settings.audio.volume : (selected.flatMap { state($0).volume } ?? 0) }

    func setVolume(_ v: Double) {
        muted = nil
        applyVolume(min(max(v, 0), 100))
    }

    private func applyVolume(_ v: Double) {
        if settings.audio.software {
            settings.audio.volume = v
            pushAudio()
        } else if let d = selected {
            update(d) { $0.volume = v }
            send(d, .volume, v)
        }
    }

    func toggleMute() {
        if let old = muted { muted = nil; applyVolume(old) } else { let old = volume; applyVolume(0); muted = old }
    }

    func switchInput(_ d: Display, to input: MonitorInput) {
        let alert = NSAlert()
        alert.messageText = "Switch the monitor to \(input.title)?"
        alert.informativeText = "The Mac's picture will disappear. To come back, use the monitor's own joystick or menu button."
        alert.addButton(withTitle: "Switch")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let lg = state(d).lgInputMethod
        monitor.write(d.id, only: physical.count == 1, code: lg ? .lgInput : .input, value: input.code(lgMethod: lg)) { ok in
            if !ok { self.message = "The monitor did not accept the input command." }
        }
    }

    // MARK: Colour

    func setColor(_ d: Display, _ change: (inout ColorSettings) -> Void) {
        for t in targets(d) { update(t) { change(&$0.color) }; applyColor(t, force: true) }
    }

    private func applyColor(_ d: Display, force: Bool = false) {
        var c = state(d).color
        let headroom = self.headroom(d)
        c.boost = min(c.boost, headroom)
        if force || c.boost > 1 { dot.set(c.boost > 1, display: d.id) }
        guard force || c != .neutral else { return }
        let t = ColorMath.tables(c)
        CGSetDisplayTransferByTable(d.id, UInt32(t.r.count), t.r, t.g, t.b)
    }

    func headroom(_ d: Display) -> Double {
        Double(Displays.screen(d.id)?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1)
    }

    func resetColor() {
        for d in displays { update(d) { $0.color = .neutral } }
        if let d = selected { dot.set(false, display: d.id) }
        CGDisplayRestoreColorSyncSettings()
    }

    // MARK: Presets and schedule

    func apply(_ p: Preset) {
        guard let d = selected else { return }
        setBrightness(d, p.brightness)
        setContrast(d, p.contrast)
        setColor(d) { let boost = $0.boost; $0 = p.color; $0.boost = boost }
    }

    func saveCurrent(into p: Preset) {
        guard let d = selected, let i = settings.presets.firstIndex(where: { $0.id == p.id }) else { return }
        let s = state(d)
        settings.presets[i].brightness = s.brightness ?? p.brightness
        settings.presets[i].contrast = s.contrast ?? p.contrast
        settings.presets[i].color = s.color
        settings.presets[i].color.boost = 1
    }

    func checkSchedule() {
        guard settings.schedulesOn else { scheduleInForce = nil; return }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let now = Schedule.active(settings.schedules, at: (c.hour ?? 0) * 60 + (c.minute ?? 0))
        guard now?.id != scheduleInForce else { return }
        scheduleInForce = now?.id
        if let s = now, let p = settings.presets.first(where: { $0.id == s.presetID }) { apply(p) }
    }

    // MARK: Resolution, sharper text, HDR, profiles

    func setMode(_ d: Display, _ key: ModeKey) {
        guard let old = Displays.current(d.id), old != key else { return }
        guard Displays.setMode(d.id, key, permanent: false) else { message = "macOS refused that resolution."; return }
        KeepChange.shared.ask("Keep \(key.title)?", revert: { _ = Displays.setMode(d.id, old, permanent: false) },
                              keep: { _ = Displays.setMode(d.id, key, permanent: true) })
    }

    func toggleFavorite(_ d: Display, _ key: ModeKey) {
        update(d) { s in
            if let i = s.favorites.firstIndex(of: key) { s.favorites.remove(at: i) } else { s.favorites.append(key) }
        }
    }

    /// Draws the desktop at double detail on a virtual screen, then shows that on the monitor.
    func startSharpText(_ d: Display, width: Int, height: Int) {
        stopSharpText()
        let hz = Displays.current(d.id)?.hz ?? 60
        guard let v = DGVirtualDisplay.make(name: "DeskGlow Sharp", width: Int32(width), height: Int32(height), hz: hz > 0 ? hz : 60, hiDPI: true, serial: 1) else {
            message = "macOS could not create the high-detail screen."
            return
        }
        sharpDisplay = v
        sharpText = "\(width) × \(height)"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard self.sharpDisplay === v else { return }
            guard Displays.mirror(d.id, of: v.displayID) else {
                self.stopSharpText()
                self.message = "macOS refused to show the high-detail screen on this monitor."
                return
            }
            self.selectedID = d.id
            KeepChange.shared.ask("Keep sharper text at \(width) × \(height)?", revert: { self.stopSharpText() })
        }
    }

    func stopSharpText() {
        guard let v = sharpDisplay else { return }
        for id in Displays.online() where CGDisplayMirrorsDisplay(id) == v.displayID { _ = Displays.mirror(id, of: nil) }
        sharpDisplay = nil
        sharpText = nil
    }

    func setHDR(_ d: Display, _ on: Bool) {
        if DGSetHDR(d.id, on) {
            KeepChange.shared.ask(on ? "Keep HDR on?" : "Keep HDR off?", revert: { _ = DGSetHDR(d.id, !on); self.scheduleRefresh() })
        } else {
            message = "macOS did not change HDR. Try System Settings > Displays."
        }
        scheduleRefresh()
    }

    func setProfile(_ d: Display, _ path: String?, hdr: Bool) {
        update(d) { if hdr { $0.hdrProfile = path } else { $0.sdrProfile = path } }
        if hdr == DGHDREnabled(d.id), !DGSetProfile(d.id, path.map { URL(fileURLWithPath: $0) }) { message = "macOS did not accept that colour profile." }
    }

    private func applyProfiles() {
        for d in physical {
            let s = state(d)
            if let path = DGHDREnabled(d.id) ? s.hdrProfile : s.sdrProfile { _ = DGSetProfile(d.id, URL(fileURLWithPath: path)) }
        }
    }

    // MARK: Layout and connection

    func rememberLayout() {
        for d in physical {
            let b = CGDisplayBounds(d.id)
            update(d) { $0.protectedMode = Displays.current(d.id); $0.protectedX = Int(b.minX); $0.protectedY = Int(b.minY) }
        }
        settings.protectLayout = true
    }

    private func restoreLayout() {
        for d in physical where CGDisplayMirrorsDisplay(d.id) == kCGNullDirectDisplay {
            let s = state(d)
            if let m = s.protectedMode, m != Displays.current(d.id) { _ = Displays.setMode(d.id, m, permanent: true) }
            let b = CGDisplayBounds(d.id)
            if let x = s.protectedX, let y = s.protectedY, x != Int(b.minX) || y != Int(b.minY) { _ = Displays.setOrigin(d.id, x: x, y: y) }
        }
    }

    /// Never allowed for the last real screen.
    func canDisconnect(_ d: Display) -> Bool {
        DGCanDisconnect() && !d.isVirtual && sharpText == nil && displays.contains { $0.id != d.id && !$0.isVirtual && CGDisplayIsActive($0.id) != 0 }
    }

    func disconnect(_ d: Display) {
        guard canDisconnect(d) else { return }
        if DGSetDisplayConnected(d.id, false) { disconnected.append(d) } else { message = "macOS did not disconnect that display." }
    }

    func reconnect(_ d: Display) {
        if DGSetDisplayConnected(d.id, true) { disconnected.removeAll { $0.id == d.id } } else { message = "macOS did not reconnect it. Quitting DeskGlow should bring it back." }
    }

    func toggleVirtual(_ v: VirtualScreen) {
        if virtual.removeValue(forKey: v.id) != nil { activeVirtual.remove(v.id); return }
        guard v.isValid else { message = "That size is outside what DeskGlow supports."; return }
        let serial = UInt32(truncatingIfNeeded: v.id.uuidString.utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }) | 2
        guard let made = DGVirtualDisplay.make(name: v.name, width: Int32(v.width), height: Int32(v.height), hz: v.hz, hiDPI: v.hiDPI, serial: serial) else {
            message = "macOS could not create that virtual screen."
            return
        }
        virtual[v.id] = made
        activeVirtual.insert(v.id)
    }

    // MARK: Sound

    private func pushAudio() {
        let a = settings.audio
        audio.gain = Float(pow(a.volume / 100, 2)) // closer to how loudness is heard
        audio.balance = Float(a.balance)
        audio.bassDB = Float(a.bass)
        audio.trebleDB = Float(a.treble)
    }

    func setAudio(_ change: (inout AudioSettings) -> Void) { change(&settings.audio); pushAudio() }

    func setSoftwareAudio(_ on: Bool) {
        muted = nil
        pushAudio()
        if on, let problem = audio.start() {
            settings.audio.software = false
            message = problem
        } else {
            settings.audio.software = on
            if !on { audio.stop() }
        }
    }

    private func outputChanged() { if settings.audio.software { setSoftwareAudio(true) } }

    // MARK: Shortcuts, links, commands

    func canPerform(_ a: KeyAction) -> Bool {
        switch a {
        case .brighter, .darker: return !physical.isEmpty
        case .louder, .quieter, .mute: return settings.audio.software || (selected.map { answers($0, .volume) } ?? false)
        default: return true
        }
    }

    func perform(_ a: KeyAction) {
        guard let d = selected else { return }
        switch a {
        case .brighter: step(d, 5)
        case .darker: step(d, -5)
        case .louder: setVolume(volume + 5); showVolume(d)
        case .quieter: setVolume(volume - 5); showVolume(d)
        case .mute: toggleMute(); showVolume(d)
        case .preset1, .preset2, .preset3, .preset4:
            let i = Int(a.rawValue - KeyAction.preset1.rawValue)
            if settings.presets.indices.contains(i) { apply(settings.presets[i]) }
        case .reset: resetColor()
        }
    }

    private func showVolume(_ d: Display) {
        LevelIndicator.shared.show(symbol: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", value: volume, on: d.id)
    }

    /// Uses the monitor's backlight first, then dims further on the Mac once that reaches zero.
    private func step(_ d: Display, _ by: Double) {
        let s = state(d)
        let level = s.brightness ?? 50
        let hardware = answers(d, .brightness)
        if hardware && (by > 0 ? s.color.dimming <= 0 : level > 0) {
            let v = min(max(level + by, 0), 100)
            setBrightness(d, v)
            LevelIndicator.shared.show(symbol: "sun.max.fill", value: v, on: d.id)
        } else {
            let v = min(max(s.color.dimming - by / 50, 0), 1)
            setColor(d) { $0.dimming = v }
            LevelIndicator.shared.show(symbol: "moon.fill", value: (1 - v) * 100, on: d.id)
        }
    }

    func open(_ url: URL) {
        guard let d = selected else { return }
        let s = state(d)
        for c in Command.parse(url) {
            switch c {
            case .brightness(let v, let rel): setBrightness(d, min(max(rel ? (s.brightness ?? 50) + v : v, 0), 100))
            case .contrast(let v, let rel): setContrast(d, min(max(rel ? (s.contrast ?? 50) + v : v, 0), 100))
            case .volume(let v, let rel): setVolume(rel ? volume + v : v)
            case .dimming(let v): setColor(d) { $0.dimming = v }
            case .warmth(let v): setColor(d) { $0.kelvin = v }
            case .preset(let name): if let p = settings.presets.first(where: { $0.name.lowercased() == name.lowercased() }) { apply(p) }
            case .muteToggle: toggleMute()
            }
        }
    }

    private func run(_ event: DisplayEvent, _ name: String) {
        guard let text = settings.commands[event.rawValue], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", text]
        p.environment = ProcessInfo.processInfo.environment.merging(["DESKGLOW_DISPLAY": name]) { $1 }
        do { try p.run() } catch { message = "The \(event.rawValue) command could not run." }
    }

    func setMediaKeys(_ on: Bool) {
        if !on { MediaKeys.shared.stop(); settings.mediaKeys = false; return }
        settings.mediaKeys = MediaKeys.shared.start()
        if !settings.mediaKeys { message = "Allow DeskGlow under Privacy & Security > Accessibility, then switch this on again." }
    }

    func setLoginItem(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { message = "macOS did not change the login setting. Move DeskGlow to Applications first." }
        loginItem = SMAppService.mainApp.status == .enabled
    }

    var report: String {
        var lines = ["DeskGlow monitor check", ProcessInfo.processInfo.operatingSystemVersionString]
        for d in displays {
            lines.append("\(d.name)\(d.isVirtual ? " (virtual)" : ""): \(Displays.current(d.id)?.title ?? "no mode")")
            for (label, code) in [("Brightness", VCP.brightness), ("Contrast", .contrast), ("Volume", .volume)] {
                switch replies[d.id]?[code] {
                case .value(let c, let m)?: lines.append("  \(label): \(c) of \(m)")
                case .unsupported?: lines.append("  \(label): not supported by the monitor")
                default: lines.append("  \(label): no answer")
                }
            }
            lines.append("  HDR: \(DGHDRSupported(d.id) ? "available" : "not available"), headroom \(String(format: "%.1f", headroom(d)))")
        }
        return lines.joined(separator: "\n")
    }

    func recheck() { monitor.reset(); for d in physical { readMonitor(d, restore: false) } }
}
