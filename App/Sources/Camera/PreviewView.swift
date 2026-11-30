import CoreImage
import MetalKit
import SwiftUI

/// Live viewfinder: draws the latest looked preview frame into a Metal layer (aspect-fill).
struct PreviewView: UIViewRepresentable {
    let frames: PreviewFrameStore
    var mirrored = false

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: PreviewRenderer.device)
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.isOpaque = true
        view.backgroundColor = .black
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        view.delegate = context.coordinator
        view.accessibilityLabel = "Viewfinder"
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.mirrored = mirrored
    }

    func makeCoordinator() -> PreviewRenderer { PreviewRenderer(frames: frames) }
}

@MainActor
final class PreviewRenderer: NSObject, MTKViewDelegate {
    static let device = MTLCreateSystemDefaultDevice()
    private static let queue = device?.makeCommandQueue()
    private static let context: CIContext? = device.map {
        CIContext(mtlDevice: $0, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
            .name: "preview",
        ])
    }
    private static let outputSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    let frames: PreviewFrameStore
    var mirrored = false

    init(frames: PreviewFrameStore) { self.frames = frames }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let image = frames.get(), let drawable = view.currentDrawable,
              let queue = Self.queue, let context = Self.context,
              let buffer = queue.makeCommandBuffer() else { return }
        let size = view.drawableSize
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return }
        // Aspect-fill, centred.
        let scale = max(size.width / e.width, size.height / e.height)
        var t = CGAffineTransform(translationX: -e.midX, y: -e.midY).concatenating(CGAffineTransform(scaleX: scale, y: scale))
        if mirrored { t = t.concatenating(CGAffineTransform(scaleX: -1, y: 1)) }
        t = t.concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
        let fitted = image.transformed(by: t).composited(over: CIImage(color: .black))
            .cropped(to: CGRect(origin: .zero, size: size))

        let destination = CIRenderDestination(width: Int(size.width), height: Int(size.height),
                                              pixelFormat: view.colorPixelFormat, commandBuffer: buffer) { drawable.texture }
        destination.colorSpace = Self.outputSpace
        _ = try? context.startTask(toRender: fitted, to: destination)
        buffer.present(drawable)
        buffer.commit()
    }
}
