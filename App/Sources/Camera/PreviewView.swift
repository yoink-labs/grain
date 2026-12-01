import CoreImage
import MetalKit
import SwiftUI

/// Live viewfinder: draws the latest looked preview frame into a Metal layer.
///
/// The frame is aspect-filled into `imageRect` (view points; it may extend past the view).
/// Wherever it doesn't cover the view, a blurred, darkened copy of the feed fills the rest.
///
/// Frames are mirrored by the camera that produced them (`LiveFrame.isFrontFacing`), never by
/// the lens the user just picked, so a stale frame is never flipped. While a camera switch is
/// pending, the last frame of the old camera is held and blurred; when the new camera's first
/// frame arrives it cross-fades in. `asMirror` shows every frame mirrored exactly once (the
/// Duo's outer-display subject preview), whichever camera produced it.
///
/// Draws only when there is something new: a new frame, a new size or rect, or a transition.
struct PreviewView: UIViewRepresentable {
    let frames: PreviewFrameStore
    /// `.null` = fill the whole view.
    var imageRect: CGRect = .null
    var asMirror = false
    /// Called with the view's layer whenever it enters (true) or leaves (false) a window: the
    /// camera rotates preview frames for that layer's screen.
    var onScreen: (@MainActor (CALayer, Bool) -> Void)?

    func makeUIView(context: Context) -> MTKView {
        let view = ScreenReportingMTKView(frame: .zero, device: PreviewRenderer.device)
        view.onScreen = onScreen
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 60
        view.isOpaque = true
        view.backgroundColor = .black
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        view.delegate = context.coordinator
        view.accessibilityLabel = "Viewfinder"
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.imageRect = imageRect
        context.coordinator.asMirror = asMirror
        (view as? ScreenReportingMTKView)?.onScreen = onScreen
    }

    final class ScreenReportingMTKView: MTKView {
        var onScreen: (@MainActor (CALayer, Bool) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onScreen?(layer, window != nil)
        }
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
    /// Blur ramp when a switch starts, and the cross-fade once the new camera delivers.
    static let blurIn: TimeInterval = 0.12
    static let fadeIn: TimeInterval = 0.28

    let frames: PreviewFrameStore
    var imageRect: CGRect = .null
    var asMirror = false

    /// What's on screen: frame sequence (or -1 for the fully blurred held frame), size, rect.
    private var drawn: (key: Int, size: CGSize, rect: CGRect)?
    /// Last frame of the camera being switched away from, and when the switch and fade began.
    private var held: LiveFrame?
    private var switchStart: TimeInterval?
    private var fadeStart: TimeInterval?

    init(frames: PreviewFrameStore) { self.frames = frames }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let frame = frames.get() else { return }
        let size = view.drawableSize
        guard size.width > 0, size.height > 0, view.bounds.width > 0 else { return }
        let now = CACurrentMediaTime()

        // A switch is pending while frames still come from another camera than the one wanted.
        let wanted = frames.wantedLens
        let switching = wanted != nil && frame.lensID != nil && frame.lensID != wanted
        if switching {
            if held == nil { held = frame; switchStart = now }
            fadeStart = nil
        } else if held != nil, fadeStart == nil {
            fadeStart = now
        }
        let blurT = switchStart.map { min(1, (now - $0) / Self.blurIn) } ?? 1
        let fadeT = fadeStart.map { min(1, (now - $0) / Self.fadeIn) } ?? 1
        if !switching, held != nil, fadeT >= 1 { held = nil; switchStart = nil; fadeStart = nil }

        let animating = (switching && blurT < 1) || held != nil
        let key = switching ? -1 : frame.sequence
        if !animating, let d = drawn, d.key == key, d.size == size, d.rect == imageRect { return }   // nothing new

        let bounds = CGRect(origin: .zero, size: size)
        let k = size.width / view.bounds.width
        let target = imageRect.isNull ? bounds
            : CGRect(x: imageRect.minX * k, y: size.height - imageRect.maxY * k, width: imageRect.width * k, height: imageRect.height * k)

        var output: CIImage
        if switching, let held {
            output = Self.compose(held, target: target, bounds: bounds, blur: 4 + 22 * blurT, asMirror: asMirror)
        } else if let held {
            let old = Self.compose(held, target: target, bounds: bounds, blur: 26, asMirror: asMirror)
            let new = Self.compose(frame, target: target, bounds: bounds, blur: 0, asMirror: asMirror)
            output = old.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: new, kCIInputTimeKey: fadeT])
        } else {
            output = Self.compose(frame, target: target, bounds: bounds, blur: 0, asMirror: asMirror)
        }
        output = output.composited(over: CIImage(color: .black)).cropped(to: bounds)

        guard let drawable = view.currentDrawable, let queue = Self.queue, let context = Self.context,
              let buffer = queue.makeCommandBuffer() else { return }
        let destination = CIRenderDestination(width: Int(size.width), height: Int(size.height),
                                              pixelFormat: view.colorPixelFormat, commandBuffer: buffer) { drawable.texture }
        destination.colorSpace = Self.outputSpace
        do {
            _ = try context.startTask(toRender: output, to: destination)
            frames.noteRendered()
        } catch {
            frames.noteRenderFailure(String(describing: error))
        }
        buffer.present(drawable)
        buffer.commit()
        drawn = (key, size, imageRect)
    }

    /// One frame, mirrored by its own camera, filled into `target`, over the ambient backdrop
    /// where it doesn't cover the view.
    static func compose(_ frame: LiveFrame, target: CGRect, bounds: CGRect, blur: Double, asMirror: Bool) -> CIImage {
        var image = frame.image
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return CIImage(color: .black).cropped(to: bounds) }
        if frame.isFrontFacing || asMirror {
            image = image.transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY)
                .concatenating(CGAffineTransform(scaleX: -1, y: 1))
                .concatenating(CGAffineTransform(translationX: e.midX, y: e.midY)))
        }
        if blur > 0 {
            image = image.clampedToExtent().applyingGaussianBlur(sigma: blur * Double(e.width) / 1000).cropped(to: image.extent)
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.06])
        }
        var output = fill(image, into: target).cropped(to: target.intersection(bounds))
        if !target.contains(bounds.insetBy(dx: 1, dy: 1)) {
            output = output.composited(over: backdrop(image, size: bounds.size))
        }
        return output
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
    /// Cropped to the screen before clamping, so the blur only ever spreads on-screen pixels
    /// (no coloured glow bleeding in from off-screen edges).
    static func backdrop(_ image: CIImage, size: CGSize) -> CIImage {
        let small = CGRect(x: 0, y: 0, width: size.width / 8, height: size.height / 8)
        return fill(image, into: small)
            .cropped(to: small)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 6)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.7, kCIInputBrightnessKey: -0.3])
            .transformed(by: CGAffineTransform(scaleX: 8, y: 8))
            .cropped(to: CGRect(origin: .zero, size: size))
    }
}
