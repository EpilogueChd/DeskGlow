import SwiftUI
import Metal
import QuartzCore

/// Asks whether to keep a display change and undoes it after 15 seconds without an answer,
/// so a setting that blanks the screen always comes back.
@MainActor final class KeepChange {
    static let shared = KeepChange()
    private var busy = false

    func ask(_ title: String, revert: @escaping () -> Void, keep: @escaping () -> Void = {}) {
        guard !busy else { revert(); return }
        busy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.show(title, revert, keep) }
    }

    private func show(_ title: String, _ revert: () -> Void, _ keep: () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Undo")
        alert.addButton(withTitle: "Keep")
        let end = Date().addingTimeInterval(15)
        func text() -> String { "Undoes itself in \(max(0, Int(end.timeIntervalSinceNow.rounded(.up)))) seconds." }
        alert.informativeText = text()
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                alert.informativeText = text()
                if Date() >= end { NSApp.abortModal() }
            }
        }
        RunLoop.main.add(t, forMode: .modalPanel)
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        t.invalidate()
        alert.window.orderOut(nil)
        busy = false
        if answer == .alertSecondButtonReturn { keep() } else { revert() }
    }
}

/// The small indicator shown when a shortcut changes brightness or volume.
@MainActor final class LevelIndicator {
    static let shared = LevelIndicator()
    private var panel: NSPanel?
    private var hide: DispatchWorkItem?

    func show(symbol: String, value: Double, on id: CGDirectDisplayID) {
        guard let screen = Displays.screen(id) ?? NSScreen.main else { return }
        let size = NSSize(width: 260, height: 56)
        let p = panel ?? NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel = p
        p.level = .screenSaver
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.contentView = NSHostingView(rootView: LevelView(symbol: symbol, value: value))
        p.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + 90, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        hide?.cancel()
        let work = DispatchWorkItem { p.orderOut(nil) }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }
}

struct LevelView: View {
    let symbol: String
    let value: Double
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 24)
            ProgressView(value: min(max(value, 0), 100), total: 100)
            Text("\(Int(value.rounded()))").monospacedDigit().frame(width: 32, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .frame(width: 260, height: 56)
        .glassPanel(cornerRadius: 28)
    }
}

/// macOS only opens up HDR brightness while HDR content is visible. This is one tiny HDR dot.
@MainActor final class HDRDot {
    private var panel: NSPanel?
    func set(_ on: Bool, display id: CGDirectDisplayID) {
        panel?.orderOut(nil)
        panel = nil
        guard on, let screen = Displays.screen(id), let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return }
        let p = NSPanel(contentRect: NSRect(x: screen.frame.minX, y: screen.frame.maxY - 2, width: 2, height: 2),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .screenSaver
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .rgba16Float
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        layer.wantsExtendedDynamicRangeContent = true
        layer.drawableSize = CGSize(width: 2, height: 2)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 2, height: 2))
        view.layer = layer
        view.wantsLayer = true
        p.contentView = view
        p.orderFrontRegardless()
        if let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 4, green: 4, blue: 4, alpha: 1)
            buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }
        panel = p
    }
}
