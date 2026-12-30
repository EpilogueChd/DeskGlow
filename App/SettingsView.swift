import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            MessageRow(model: model).padding([.horizontal, .top], 12)
            TabView {
                DisplayTab(model: model).tabItem { Text("Display") }
                PresetTab(model: model).tabItem { Text("Presets") }
                SoundTab(model: model).tabItem { Text("Sound") }
                PIPTab(pip: model.pip).tabItem { Text("Picture in Picture") }
                VirtualTab(model: model).tabItem { Text("Virtual Screens") }
                AutomationTab(model: model).tabItem { Text("Automation") }
                GeneralTab(model: model).tabItem { Text("General") }
            }
            .padding(12)
        }
        .frame(minWidth: 620, minHeight: 520)
    }
}

struct DisplayTab: View {
    @ObservedObject var model: AppModel
    @State private var profiles: [URL] = []

    var body: some View {
        Form {
            Picker("Display", selection: $model.selectedID) { ForEach(model.displays) { Text($0.name).tag($0.id) } }
            if let d = model.selected { details(d) }
            ForEach(model.disconnected) { d in
                HStack { Text("\(d.name) is disconnected"); Spacer(); Button("Reconnect") { model.reconnect(d) } }
            }
        }
        .formStyle(.grouped)
        .onAppear { profiles = Displays.profiles() }
    }

    @ViewBuilder private func details(_ d: Display) -> some View {
        Section("Sharper text") {
            Text("Draws everything at double detail, then fits it to the monitor. Smaller sizes give larger, smoother text and less room.").font(.callout).foregroundStyle(.secondary)
            if let on = model.sharpText {
                HStack { Text("On at \(on)"); Spacer(); Button("Turn off") { model.stopSharpText() } }
            } else {
                Menu("Turn on") {
                    ForEach(sizes(d), id: \.self) { key in
                        Button("Looks like \(key.width) × \(key.height)") { model.startSharpText(d, width: key.width, height: key.height) }
                    }
                }
                .disabled(d.isVirtual)
            }
        }
        Section("Resolution") {
            ModeMenu(model: model, display: d)
            if let now = Displays.current(d.id) {
                Button(model.state(d).favorites.contains(now) ? "Remove current from favorites" : "Add current to favorites") { model.toggleFavorite(d, now) }
            }
        }
        Section("HDR and color profile") {
            if DGHDRSupported(d.id) {
                Toggle("HDR", isOn: Binding(get: { DGHDREnabled(d.id) }, set: { model.setHDR(d, $0) }))
            } else {
                Text("macOS reports no HDR mode for this display.").foregroundStyle(.secondary)
            }
            profilePicker("Normal profile", d, hdr: false)
            if DGHDRSupported(d.id) { profilePicker("HDR profile", d, hdr: true) }
        }
        Section("Layout and connection") {
            Toggle("Restore layout after sleep or reconnecting", isOn: $model.settings.protectLayout)
            Button("Remember current layout") { model.rememberLayout() }
            Toggle("Use LG's own input command", isOn: Binding(get: { model.state(d).lgInputMethod }, set: { v in model.update(d) { $0.lgInputMethod = v } }))
            Button("Disconnect this display") { model.disconnect(d) }.disabled(!model.canDisconnect(d))
            if !model.canDisconnect(d) { Text("Disconnecting needs a second real screen, so you can't lose your only picture.").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func sizes(_ d: Display) -> [ModeKey] {
        guard let top = Displays.modes(d.id).max(by: { $0.key.pixelWidth * $0.key.pixelHeight < $1.key.pixelWidth * $1.key.pixelHeight })?.key else { return [] }
        return Scaling.sizes(nativeWidth: top.pixelWidth, nativeHeight: top.pixelHeight)
            .map { ModeKey(width: $0.width, height: $0.height, pixelWidth: $0.width * 2, pixelHeight: $0.height * 2, hz: 0) }
    }

    private func profilePicker(_ title: String, _ d: Display, hdr: Bool) -> some View {
        let s = model.state(d)
        let current = (hdr ? s.hdrProfile : s.sdrProfile) ?? ""
        return Picker(title, selection: Binding(get: { current }, set: { model.setProfile(d, $0.isEmpty ? nil : $0, hdr: hdr) })) {
            Text("Leave to macOS").tag("")
            ForEach(profiles, id: \.path) { Text($0.deletingPathExtension().lastPathComponent).tag($0.path) }
        }
    }
}

struct PresetTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            Section("Presets") {
                ForEach($model.settings.presets) { $p in
                    HStack {
                        TextField("Name", text: $p.name).labelsHidden()
                        Button("Apply") { model.apply(p) }
                        Button("Save current look") { model.saveCurrent(into: p) }
                        Button("Delete", role: .destructive) { model.settings.presets.removeAll { $0.id == p.id } }
                    }
                }
                Button("Add preset") { model.settings.presets.append(Preset(name: "New", brightness: 50, contrast: 70, color: .neutral)) }
                Text("The first four appear in the menu and on Control-Option-1 to 4.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Schedule") {
                Toggle("Change presets by time", isOn: Binding(get: { model.settings.schedulesOn }, set: { model.settings.schedulesOn = $0; model.checkSchedule() }))
                ForEach($model.settings.schedules) { $s in
                    HStack {
                        DatePicker("At", selection: time($s.minute), displayedComponents: .hourAndMinute).labelsHidden()
                        Picker("Preset", selection: $s.presetID) { ForEach(model.settings.presets) { Text($0.name).tag($0.id) } }.labelsHidden()
                        Toggle("On", isOn: $s.enabled)
                        Button("Delete", role: .destructive) { model.settings.schedules.removeAll { $0.id == s.id } }
                    }
                }
                Button("Add time") { if let p = model.settings.presets.first { model.settings.schedules.append(Schedule(minute: 1200, presetID: p.id)) } }
                    .disabled(model.settings.presets.isEmpty)
            }
        }
        .formStyle(.grouped)
    }

    private func time(_ minute: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minute.wrappedValue / 60, minute: minute.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    minute.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                })
    }
}

struct SoundTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        let a = model.settings.audio
        Form {
            Toggle("Adjust sound on the Mac", isOn: Binding(get: { a.software }, set: { model.setSoftwareAudio($0) }))
            Text("Use this if the monitor ignores volume commands, or for tone and balance. macOS asks for permission the first time.").font(.callout).foregroundStyle(.secondary)
            Group {
                SliderRow(title: "Volume", symbol: "speaker.wave.2", value: a.volume) { v in model.setVolume(v) }
                SliderRow(title: "Balance", symbol: "arrow.left.and.right", value: a.balance, range: -1...1, text: { String(format: "%+.1f", $0) }) { v in model.setAudio { $0.balance = v } }
                SliderRow(title: "Bass", symbol: "waveform", value: a.bass, range: -12...12, text: { String(format: "%+.0f dB", $0) }) { v in model.setAudio { $0.bass = v } }
                SliderRow(title: "Treble", symbol: "waveform.path", value: a.treble, range: -12...12, text: { String(format: "%+.0f dB", $0) }) { v in model.setAudio { $0.treble = v } }
            }
            .disabled(!a.software)
        }
        .formStyle(.grouped)
    }
}

struct PIPTab: View {
    @ObservedObject var pip: PIPManager
    @State private var fps = 30
    var body: some View {
        Form {
            if let m = pip.message { Text(m) }
            HStack {
                Button("Find screens and windows") { pip.refresh() }
                Picker("Frames per second", selection: $fps) { ForEach([15, 30, 60, 100], id: \.self) { Text("\($0)").tag($0) } }
            }
            ForEach(pip.windows) { PIPControls(window: $0) }
            Section("Open in a floating window") {
                ForEach(pip.sources) { s in
                    HStack { Text(s.title).lineLimit(1); Spacer(); Button("Open") { pip.open(s, fps: fps) } }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct PIPControls: View {
    @ObservedObject var window: PIPWindow
    @State private var problem: String?
    var body: some View {
        Section(window.title) {
            SliderRow(title: "Sharpness", symbol: "triangle", value: window.filter.sharpness, range: 0...2, text: two) { window.filter.sharpness = $0 }
            SliderRow(title: "Saturation", symbol: "drop", value: window.filter.saturation, range: 0...2, text: two) { window.filter.saturation = $0 }
            SliderRow(title: "Contrast", symbol: "circle.lefthalf.filled", value: window.filter.contrast, range: 0.5...1.5, text: two) { window.filter.contrast = $0 }
            SliderRow(title: "Brightness", symbol: "sun.max", value: window.filter.brightness, range: -0.5...0.5, text: two) { window.filter.brightness = $0 }
            SliderRow(title: "Zoom", symbol: "plus.magnifyingglass", value: window.filter.zoom, range: 1...4, text: two) { window.filter.zoom = $0 }
            HStack {
                Toggle("Mirror", isOn: $window.filter.flip)
                Button("Rotate") { window.filter.quarterTurns += 1 }
                Button(window.filter.lut == nil ? "Load color table…" : "Remove color table") { toggleLUT() }
                Menu("Fill screen") {
                    ForEach(NSScreen.screens, id: \.self) { s in Button(s.localizedName) { window.fill(s) } }
                    Button("Back to a window") { window.unfill() }
                }
                Button("Close") { window.close() }
            }
            if let p = problem { Text(p).font(.callout) }
        }
    }

    private func two(_ v: Double) -> String { String(format: "%.2f", v) }

    private func toggleLUT() {
        problem = nil
        if window.filter.lut != nil { window.filter.lut = nil; return }
        let panel = NSOpenPanel()
        if let type = UTType(filenameExtension: "cube") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { window.filter.lut = try CubeLUT(text: String(contentsOf: url, encoding: .utf8)) } catch { problem = error.localizedDescription }
    }
}

struct VirtualTab: View {
    @ObservedObject var model: AppModel
    @State private var draft = VirtualScreen(name: "Virtual Screen", width: 1920, height: 1080, hz: 60, hiDPI: true)
    var body: some View {
        Form {
            Section("New virtual screen") {
                TextField("Name", text: $draft.name)
                TextField("Width", value: $draft.width, format: .number.grouping(.never))
                TextField("Height", value: $draft.height, format: .number.grouping(.never))
                TextField("Refresh rate", value: $draft.hz, format: .number)
                Toggle("Double detail (HiDPI)", isOn: $draft.hiDPI)
                Button("Add") { model.settings.virtualScreens.append(draft); draft.id = UUID() }.disabled(!draft.isValid || draft.name.isEmpty)
            }
            Section("Saved") {
                ForEach(model.settings.virtualScreens) { v in
                    let on = model.activeVirtual.contains(v.id)
                    HStack {
                        Text("\(v.name): \(v.width) × \(v.height)")
                        Spacer()
                        Button(on ? "Turn off" : "Turn on") { model.toggleVirtual(v) }
                        Button("Delete", role: .destructive) { model.settings.virtualScreens.removeAll { $0.id == v.id } }.disabled(on)
                    }
                }
                Text("Use Picture in Picture to see a virtual screen. All of them close when DeskGlow quits.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct AutomationTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            Section("Run a command when a display changes") {
                ForEach(DisplayEvent.allCases) { e in
                    TextField(e.rawValue.capitalized, text: Binding(get: { model.settings.commands[e.rawValue] ?? "" }, set: { model.settings.commands[e.rawValue] = $0 }))
                }
                Text("These run as you, in /bin/sh. The display's name is in $DESKGLOW_DISPLAY.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Links for Shortcuts and Terminal") {
                Text("deskglow://set?brightness=40&volume=30\ndeskglow://set?brightness=-10\ndeskglow://set?preset=Night\ndeskglow://mute").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Text("In Shortcuts, use Open URLs. In Terminal, use open -g followed by the link in quotes.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct GeneralTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            Toggle("Start at login", isOn: Binding(get: { model.loginItem }, set: { model.setLoginItem($0) }))
            Toggle("Restore monitor settings at start and after sleep", isOn: $model.settings.restoreOnLaunch)
            Toggle("Use the keyboard's brightness and volume keys", isOn: Binding(get: { model.settings.mediaKeys }, set: { model.setMediaKeys($0) }))
            Toggle("Change all monitors together", isOn: $model.settings.syncAll)
            Section("Shortcuts (Control-Option plus)") {
                Text("Up and Down: brightness\nLeft and Right: volume\nM: mute\n1 to 4: presets\n0: reset color, if the screen gets too dark")
            }
            Section("Monitor check") {
                Text(model.report).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                HStack {
                    Button("Check again") { model.recheck() }
                    Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(model.report, forType: .string) }
                }
            }
        }
        .formStyle(.grouped)
    }
}
