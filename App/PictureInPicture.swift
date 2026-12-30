import SwiftUI
import ScreenCaptureKit
import CoreImage
import Metal
import QuartzCore

struct PIPFilter {
    var sharpness = 0.0, saturation = 1.0, contrast = 1.0, brightness = 0.0
    var zoom = 1.0
    var flip = false
    var quarterTurns = 0
    var lut: CubeLUT?
}

/// Draws captured frames, with filters, into a layer.
final class PIPRenderer: NSObject, SCStreamOutput {
    let layer = CAMetalLayer()
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let context: CIContext
    private let lock = NSLock()
    private var filter = PIPFilter()
    private var lutData: Data?

    static func make() -> PIPRenderer? {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { return nil }
        return PIPRenderer(device: d, queue: q)
    }

    private init(device d: MTLDevice, queue q: MTLCommandQueue) {
        device = d
        queue = q
        context = CIContext(mtlCommandQueue: q)
        super.init()
        layer.device = d
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = false
        layer.contentsGravity = .resizeAspect
    }

    func set(_ f: PIPFilter) {
        lock.lock(); defer { lock.unlock() }
        filter = f
        lutData = f.lut.map { l in l.rgba.withUnsafeBufferPointer { Data(buffer: $0) } }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        lock.lock(); let f = filter, lut = lutData; lock.unlock()
        var image = CIImage(cvPixelBuffer: pixels)
        if f.zoom > 1 {
            let e = image.extent
            image = image.cropped(to: e.insetBy(dx: e.width * (1 - 1 / f.zoom) / 2, dy: e.height * (1 - 1 / f.zoom) / 2))
        }
        if f.sharpness > 0 { image = image.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: f.sharpness]) }
        image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: f.saturation, kCIInputContrastKey: f.contrast, kCIInputBrightnessKey: f.brightness])
        if let lut = lut, let size = f.lut?.size, let space = CGColorSpace(name: CGColorSpace.sRGB) {
            image = image.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": size, "inputCubeData": lut, "inputColorSpace": space])
        }
        if f.flip { image = image.transformed(by: CGAffineTransform(scaleX: -1, y: 1)) }
        if f.quarterTurns % 4 != 0 { image = image.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(f.quarterTurns % 4) * .pi / 2)) }
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let size = CGSize(width: image.extent.width.rounded(), height: image.extent.height.rounded())
        guard size.width >= 1, size.height >= 1 else { return }
        if layer.drawableSize != size { layer.drawableSize = size }
        guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        context.render(image, to: drawable.texture, commandBuffer: buffer, bounds: CGRect(origin: .zero, size: size),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
        buffer.present(drawable)
        buffer.commit()
    }
}

@MainActor final class PIPWindow: NSObject, ObservableObject, NSWindowDelegate, SCStreamDelegate {
    @Published var filter = PIPFilter() { didSet { renderer.set(filter) } }
    let title: String
    private let renderer: PIPRenderer
    private var stream: SCStream?
    private var window: NSWindow?
    private let onClose: (PIPWindow) -> Void

    init?(title: String, onClose: @escaping (PIPWindow) -> Void) {
        guard let r = PIPRenderer.make() else { return nil }
        renderer = r
        self.title = title
        self.onClose = onClose
        super.init()
    }

    func start(filter content: SCContentFilter, size: CGSize, fps: Int) async throws {
        let config = SCStreamConfiguration()
        config.width = max(2, Int(size.width))
        config.height = max(2, Int(size.height))
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        let s = SCStream(filter: content, configuration: config, delegate: self)
        try s.addStreamOutput(renderer, type: .screen, sampleHandlerQueue: DispatchQueue(label: "deskglow.pip"))
        try await s.startCapture()
        stream = s

        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: max(120, 640 * size.height / max(size.width, 1))),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        w.title = title
        w.level = .floating
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.delegate = self
        let view = NSView()
        view.layer = renderer.layer
        view.wantsLayer = true
        w.contentView = view
        w.center()
        w.orderFrontRegardless()
        window = w
    }

    /// Fills another screen with the picture, for example a teleprompter or projector.
    func fill(_ screen: NSScreen) {
        window?.styleMask = [.borderless, .nonactivatingPanel]
        window?.setFrame(screen.frame, display: true)
    }

    func unfill() {
        window?.styleMask = [.titled, .closable, .resizable, .nonactivatingPanel]
        window?.setContentSize(NSSize(width: 640, height: 360))
        window?.center()
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        let s = stream
        stream = nil
        Task { try? await s?.stopCapture() }
        onClose(self)
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.close() }
    }
}

extension PIPWindow: Identifiable {}

struct PIPSource: Identifiable {
    let id: String
    let title: String
    let filter: SCContentFilter
    let size: CGSize
}

@MainActor final class PIPManager: ObservableObject {
    @Published var sources: [PIPSource] = []
    @Published var windows: [PIPWindow] = []
    @Published var message: String?

    func refresh() {
        Task {
            do {
                let c = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                let mine = c.applications.filter { $0.processID == getpid() }
                var list = c.displays.map { d -> PIPSource in
                    let name = Displays.screen(d.displayID)?.localizedName ?? "Screen \(d.displayID)"
                    return PIPSource(id: "d\(d.displayID)", title: "Screen: \(name)",
                                     filter: SCContentFilter(display: d, excludingApplications: mine, exceptingWindows: []),
                                     size: CGSize(width: d.width, height: d.height))
                }
                for w in c.windows where w.windowLayer == 0 && w.frame.width > 100 && w.owningApplication?.processID != getpid() {
                    let app = w.owningApplication?.applicationName ?? "Window"
                    let title = w.title ?? ""
                    list.append(PIPSource(id: "w\(w.windowID)", title: title.isEmpty ? app : "\(app): \(title)",
                                          filter: SCContentFilter(desktopIndependentWindow: w),
                                          size: CGSize(width: w.frame.width * 2, height: w.frame.height * 2)))
                }
                sources = list
                message = nil
            } catch {
                message = "Allow DeskGlow under System Settings > Privacy & Security > Screen & System Audio Recording, then reopen it."
            }
        }
    }

    func open(_ source: PIPSource, fps: Int) {
        guard let w = PIPWindow(title: source.title, onClose: { [weak self] closed in self?.windows.removeAll { $0 === closed } }) else { return }
        Task {
            do {
                try await w.start(filter: source.filter, size: source.size, fps: fps)
                windows.append(w)
            } catch { message = error.localizedDescription }
        }
    }
}
