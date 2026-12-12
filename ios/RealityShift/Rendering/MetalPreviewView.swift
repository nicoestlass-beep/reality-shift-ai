import CoreImage
import MetalKit
import SwiftUI

/// Latest-frame mailbox shared between the camera queue and the main thread.
final class FrameMailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var image: CIImage?
    func put(_ i: CIImage) { lock.lock(); image = i; lock.unlock() }
    func take() -> CIImage? { lock.lock(); defer { image = nil; lock.unlock() }; return image }
}

/// Displays CIImages with Metal at the display refresh rate (aspect-fill, no copies to the CPU).
final class MetalPreviewView: MTKView {
    let ciContext: CIContext
    private let queue: MTLCommandQueue
    nonisolated let mailbox = FrameMailbox()

    init(device: MTLDevice, context: CIContext) {
        self.ciContext = context
        self.queue = device.makeCommandQueue()!
        super.init(frame: .zero, device: device)
        framebufferOnly = false
        isPaused = true                 // we draw on demand when a frame arrives
        enableSetNeedsDisplay = false
        colorPixelFormat = .bgra8Unorm
        contentMode = .scaleAspectFill
        backgroundColor = .black
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Thread-safe; called from the camera queue. Only the newest frame is drawn.
    nonisolated func display(_ image: CIImage) {
        mailbox.put(image)
        Task { @MainActor [weak self] in self?.draw() }
    }

    override func draw(_ rect: CGRect) {
        guard let image = mailbox.take(), let drawable = currentDrawable, let buffer = queue.makeCommandBuffer() else { return }
        let target = CGRect(origin: .zero, size: drawableSize)
        let scale = max(target.width / image.extent.width, target.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = (target.width - scaled.extent.width) / 2 - scaled.extent.minX
        let dy = (target.height - scaled.extent.height) / 2 - scaled.extent.minY
        let placed = scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))
        let dest = CIRenderDestination(width: Int(target.width), height: Int(target.height),
                                       pixelFormat: colorPixelFormat, commandBuffer: buffer,
                                       mtlTextureProvider: { drawable.texture })
        _ = try? ciContext.startTask(toRender: placed.cropped(to: target), to: dest)
        buffer.present(drawable)
        buffer.commit()
    }
}

struct MetalPreview: UIViewRepresentable {
    let view: MetalPreviewView
    func makeUIView(context: Context) -> MetalPreviewView { view }
    func updateUIView(_ uiView: MetalPreviewView, context: Context) {}
}
