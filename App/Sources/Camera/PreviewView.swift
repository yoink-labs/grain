import CoreImage
import MetalKit
import SwiftUI

/// Live viewfinder: draws the latest looked preview frame into a Metal layer.
///
/// The frame is aspect-filled into `photoRect` (the photo's frame, in view points; it may
/// extend past the view when the viewfinder fills the screen). Wherever the photo frame
/// doesn't cover the view, a blurred, darkened copy of the live feed fills the rest, so the
/// whole screen is camera and never a black bar.
struct PreviewView: UIViewRepresentable {
    let frames: PreviewFrameStore
    var mirrored = false
    /// `.null` = fill the whole view.
    var photoRect: CGRect = .null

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
        context.coordinator.photoRect = photoRect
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
    var photoRect: CGRect = .null

    init(frames: PreviewFrameStore) { self.frames = frames }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard var image = frames.get(), let drawable = view.currentDrawable,
              let queue = Self.queue, let context = Self.context,
              let buffer = queue.makeCommandBuffer() else { return }
        let size = view.drawableSize
        let e = image.extent
        guard e.width > 0, e.height > 0, view.bounds.width > 0 else { return }
        if mirrored {
            image = image.transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY)
                .concatenating(CGAffineTransform(scaleX: -1, y: 1))
                .concatenating(CGAffineTransform(translationX: e.midX, y: e.midY)))
        }
        let bounds = CGRect(origin: .zero, size: size)
        // Points (top-left origin) → drawable pixels (Core Image: bottom-left origin).
        let k = size.width / view.bounds.width
        let target = photoRect.isNull ? bounds
            : CGRect(x: photoRect.minX * k, y: size.height - photoRect.maxY * k, width: photoRect.width * k, height: photoRect.height * k)

        var output = Self.fill(image, into: target).cropped(to: target.intersection(bounds))
        if !target.contains(bounds.insetBy(dx: 1, dy: 1)) {
            output = output.composited(over: Self.backdrop(image, size: size))
        }
        output = output.composited(over: CIImage(color: .black)).cropped(to: bounds)

        let destination = CIRenderDestination(width: Int(size.width), height: Int(size.height),
                                              pixelFormat: view.colorPixelFormat, commandBuffer: buffer) { drawable.texture }
        destination.colorSpace = Self.outputSpace
        _ = try? context.startTask(toRender: output, to: destination)
        buffer.present(drawable)
        buffer.commit()
    }

    /// Aspect-fills `image` into `rect`, centred.
    static func fill(_ image: CIImage, into rect: CGRect) -> CIImage {
        let e = image.extent
        let s = max(rect.width / e.width, rect.height / e.height)
        return image.transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY)))
    }

    /// Soft, dark ambient fill: the feed filled to the whole view, blurred at 1/8 resolution.
    static func backdrop(_ image: CIImage, size: CGSize) -> CIImage {
        let small = CGRect(x: 0, y: 0, width: size.width / 8, height: size.height / 8)
        return fill(image, into: small)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 6)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.85, kCIInputBrightnessKey: -0.18])
            .transformed(by: CGAffineTransform(scaleX: 8, y: 8))
            .cropped(to: CGRect(origin: .zero, size: size))
    }
}
