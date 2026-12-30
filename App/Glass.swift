import SwiftUI

// Apple's Liquid Glass where the Mac and the developer tools have it (macOS 26, Xcode 26 tools);
// otherwise Apple's standard materials and buttons. Sliders, toggles, menus and tabs get it from macOS itself.
extension View {
    @ViewBuilder func glassPanel(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
        }
        #else
        self.background(.regularMaterial, in: shape)
        #endif
    }

    @ViewBuilder func glassButton() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { self.buttonStyle(.glass) } else { self.buttonStyle(.bordered) }
        #else
        self.buttonStyle(.bordered)
        #endif
    }
}

/// Groups neighbouring glass so it blends the way Apple's controls do.
struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { GlassEffectContainer(spacing: 8) { content() } } else { content() }
        #else
        content()
        #endif
    }
}
