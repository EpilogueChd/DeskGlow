import SwiftUI

struct SliderRow: View {
    let title: String
    let symbol: String
    let value: Double
    var range: ClosedRange<Double> = 0...100
    var text: (Double) -> String = { "\(Int($0.rounded()))" }
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(title).fixedSize().frame(width: 96, alignment: .leading)
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: set), in: range)
                .accessibilityLabel(title)
            Text(text(value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
        }
    }
}

func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

struct MessageRow: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let m = model.message {
            HStack(alignment: .top) {
                Text(m).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Dismiss") { model.message = nil }.controlSize(.small)
            }
            .padding(8)
            .glassPanel(cornerRadius: 12)
        }
    }
}

struct MenuView: View {
    @ObservedObject var model: AppModel
    @State private var showColor = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MessageRow(model: model)
            if model.displays.count > 1 {
                Picker("Display", selection: $model.selectedID) {
                    ForEach(model.displays) { Text($0.name).tag($0.id) }
                }
            } else {
                Text(model.selected?.name ?? "No display found").font(.headline)
            }
            if let d = model.selected { controls(d) }
            Divider()
            HStack {
                Button("Settings…") { SettingsWindow.show() }.glassButton()
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.glassButton()
            }
        }
        .padding(14)
        .frame(width: 350)
    }

    @ViewBuilder private func controls(_ d: Display) -> some View {
        let s = model.state(d)
        SliderRow(title: "Brightness", symbol: "sun.max", value: s.brightness ?? 50) { model.setBrightness(d, $0) }
            .disabled(!model.answers(d, .brightness))
        SliderRow(title: "Contrast", symbol: "circle.lefthalf.filled", value: s.contrast ?? 50) { model.setContrast(d, $0) }
            .disabled(!model.answers(d, .contrast))
        SliderRow(title: "Extra dimming", symbol: "moon", value: s.color.dimming, range: 0...1, text: percent) { v in model.setColor(d) { $0.dimming = v } }
        SliderRow(title: "Volume", symbol: "speaker.wave.2", value: model.volume) { model.setVolume($0) }
            .disabled(!model.canPerform(.louder))
        if !model.answers(d, .brightness) && !d.isVirtual {
            Text("This monitor is not answering brightness commands. Extra dimming still works.").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !model.canPerform(.louder) {
            Button("Use software volume") { model.setSoftwareAudio(true) }.controlSize(.small)
        }
        GlassGroup {
            HStack {
                ForEach(model.settings.presets.prefix(4)) { p in
                    Button { model.apply(p) } label: { Text(p.name).lineLimit(1).frame(maxWidth: .infinity) }.glassButton()
                }
            }
        }
        DisclosureGroup("Color", isExpanded: $showColor) { ColorControls(model: model, display: d) }
        HStack {
            ModeMenu(model: model, display: d)
            Menu("Input") {
                ForEach(MonitorInput.allCases) { i in Button(i.title) { model.switchInput(d, to: i) } }
            }
        }
    }
}

struct ColorControls: View {
    @ObservedObject var model: AppModel
    let display: Display

    var body: some View {
        let c = model.state(display).color
        let headroom = model.headroom(display)
        VStack(spacing: 8) {
            SliderRow(title: "Warmth", symbol: "thermometer.medium", value: c.kelvin, range: 2700...9000, text: { "\(Int($0))K" }) { v in set { $0.kelvin = v } }
            SliderRow(title: "Gamma", symbol: "slider.horizontal.3", value: c.gamma, range: 0.6...1.6, text: { String(format: "%.2f", $0) }) { v in set { $0.gamma = v } }
            SliderRow(title: "Red", symbol: "r.circle", value: c.red, range: 0.5...1, text: percent) { v in set { $0.red = v } }
            SliderRow(title: "Green", symbol: "g.circle", value: c.green, range: 0.5...1, text: percent) { v in set { $0.green = v } }
            SliderRow(title: "Blue", symbol: "b.circle", value: c.blue, range: 0.5...1, text: percent) { v in set { $0.blue = v } }
            if headroom > 1.05 {
                SliderRow(title: "HDR boost", symbol: "sun.max.trianglebadge.exclamationmark", value: c.boost, range: 1...headroom, text: percent) { v in set { $0.boost = v } }
            }
            HStack { Spacer(); Button("Reset color") { model.resetColor() }.controlSize(.small) }
        }
        .padding(.top, 6)
    }

    private func set(_ change: (inout ColorSettings) -> Void) { model.setColor(display, change) }
}

struct ModeMenu: View {
    @ObservedObject var model: AppModel
    let display: Display

    var body: some View {
        let modes = Displays.modes(display.id)
        let current = Displays.current(display.id)
        let favorites = model.state(display).favorites
        Menu(current?.title ?? "Resolution") {
            if !favorites.isEmpty {
                Section("Favorites") { ForEach(favorites, id: \.self) { row($0, current) } }
            }
            Section("All") { ForEach(modes) { row($0.key, current) } }
        }
        .disabled(model.sharpText != nil)
    }

    private func row(_ key: ModeKey, _ current: ModeKey?) -> some View {
        Button((key == current ? "✓ " : "") + key.title) { model.setMode(display, key) }
    }
}
