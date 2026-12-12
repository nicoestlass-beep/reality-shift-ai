import CoreImage
import MetalKit
import SwiftUI

/// Displays CIImages with Metal at the display refresh rate (aspect-fill, no copies to the CPU).
final class MetalPreviewView: MTKView {
    let ciContext: CIContext
    private let queue: MTLCommandQueue
    private let lock = NSLock()
    private var pending: CIImage?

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

    /// Thread-safe; called from the camera queue.
    func display(_ image: CIImage) {
        lock.lock(); pending = image; lock.unlock()
        DispatchQueue.main.async { self.draw() }
    }

    override func draw(_ rect: CGRect) {
        lock.lock(); let image = pending; pending = nil; lock.unlock()
        guard let image, let drawable = currentDrawable, let buffer = queue.makeCommandBuffer() else { return }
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
