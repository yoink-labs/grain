import AVKit
import CaptureKit
import DevelopCore
import SwiftUI

/// The camera, like the system camera: the viewfinder fills the whole screen in every
/// orientation and on every screen (iPhone, iPhone Duo inner and outer, iPad), and every
/// control floats over it; the last shot is a small button.
struct CameraScreen: View {
    @Environment(AppModel.self) private var app
    @Binding var showGallery: Bool

    var body: some View {
        let camera = app.camera
        GeometryReader { proxy in
            let kind = CameraLayoutKind.choose(size: proxy.size, fold: FoldReader.activeFold(proxy))
            ZStack {
                Color.black.ignoresSafeArea()
                switch kind {
                case .fullScreen:
                    let occlusions = OcclusionReader.regions(proxy)
                    let i = proxy.safeAreaInsets
                    CameraOverlayLayout(showGallery: $showGallery,
                                        insets: EdgeInsets(top: OcclusionReader.topInset(insets: i, occlusions: occlusions),
                                                           leading: i.leading, bottom: i.bottom, trailing: i.trailing))
                        .ignoresSafeArea()
                case .tripod:
                    // Only chosen when the system reports a fold (iOS 27.1+).
                    if #available(iOS 27.1, *) { TripodCameraLayout(showGallery: $showGallery) }
                }
            }
            .animation(.smooth(duration: 0.35), value: kind)
            .overlay(alignment: .center) {
                if LayoutDebug.enabled { LayoutDebug.overlay(proxy, kind: kind) }
            }
            .overlay {
                // `-subjectPreviewDemo`: the outer-display accessory's content, full screen, for
                // checking it where the system won't present the accessory (the Simulator).
                if LaunchFlags.subjectPreviewDemo { SubjectPreview(camera: camera) }
            }
        }
        .background(InterfaceOrientationReader { camera.setInterfaceOrientation($0) })
        // Volume buttons (and Camera Control) take a photo, as in the system camera.
        .onCameraCaptureEvent(isEnabled: app.settings.volumeButtonsCapture && camera.isRunning && !showGallery) { event in
            if event.phase == .ended { camera.captureEventPressed() }
        }
        .modifier(SubjectPreviewAccessory(camera: camera))
        .statusBarHidden()
    }
}

// MARK: - Full screen (iPhone, Duo inner and outer, iPad)

struct CameraOverlayLayout: View {
    @Environment(AppModel.self) private var app
    @Binding var showGallery: Bool
    /// Safe-area insets of the screen (top already reduced to what occlusions need).
    let insets: EdgeInsets

    static let topBarHeight: CGFloat = 52
    static let bottomControlsHeight: CGFloat = 196
    /// Side columns: the settings column on the leading edge, the shutter column on the trailing
    /// edge, and the lens pills along the bottom.
    static let sideLeading: CGFloat = 64
    static let sideTrailing: CGFloat = 112
    static let sideBottom: CGFloat = 64
    /// The bottom-bar controls stay this wide at most on big screens (Duo inner, iPad), centred.
    static let bottomControlsMaxWidth: CGFloat = 520
    /// Screens shorter than this, held wide, use the side columns (`usesSideControls`).
    static let sideControlsMaxHeight: CGFloat = 560

    /// Side columns only for a short, wide screen: a phone (or the Duo's outer display) held
    /// sideways. Big wide screens (the Duo's inner display held open, iPad) keep the bottom bar,
    /// like the system camera; there the side columns read as a rotated UI.
    static func usesSideControls(_ size: CGSize) -> Bool {
        size.width > size.height && size.height < sideControlsMaxHeight
    }

    var body: some View {
        let camera = app.camera
        GeometryReader { proxy in
            let size = proxy.size
            let sideControls = Self.usesSideControls(size)
            ZStack(alignment: .topLeading) {
                Viewfinder(camera: camera, band: band(size, sideControls: sideControls),
                           clearInsets: clearInsets(sideControls: sideControls))
                    .frame(width: size.width, height: size.height)
                if sideControls {
                    SideColumnControls(camera: camera, showGallery: $showGallery, insets: insets)
                } else {
                    BottomBarControls(camera: camera, showGallery: $showGallery, insets: insets)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    /// Where a frame that can't fill the screen is centred: between the top and bottom controls.
    private func band(_ size: CGSize, sideControls: Bool) -> ClosedRange<CGFloat>? {
        let top = sideControls ? 0 : insets.top + Self.topBarHeight
        let bottom = sideControls ? size.height : size.height - insets.bottom - Self.bottomControlsHeight
        return top < bottom ? top...bottom : nil
    }

    /// Space the floating controls cover, so badges and banners stay clear of them.
    private func clearInsets(sideControls: Bool) -> EdgeInsets {
        sideControls
            ? EdgeInsets(top: insets.top, leading: insets.leading + Self.sideLeading, bottom: insets.bottom + Self.sideBottom,
                         trailing: insets.trailing + Self.sideTrailing)
            : EdgeInsets(top: insets.top + Self.topBarHeight, leading: 0, bottom: insets.bottom + Self.bottomControlsHeight, trailing: 0)
    }
}

/// Bottom bar (portrait, and big wide screens): settings across the top, looks · lenses ·
/// last shot / shutter / flip at the bottom.
struct BottomBarControls: View {
    let camera: CameraModel
    @Binding var showGallery: Bool
    let insets: EdgeInsets

    var body: some View {
        ZStack {
            // Scrims run the full width so there's no seam at the safe-area edges.
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: insets.top + CameraOverlayLayout.topBarHeight + 24)
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                    .frame(height: insets.bottom + CameraOverlayLayout.bottomControlsHeight + 24)
            }
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                TopBar(camera: camera)
                    .frame(height: CameraOverlayLayout.topBarHeight)
                    .padding(.top, insets.top)
                Spacer(minLength: 0)
                VStack(spacing: 14) {
                    LookStrip(camera: camera, axis: .horizontal)
                    LensPills(camera: camera)
                    HStack {
                        LastShotButton(camera: camera, showGallery: $showGallery)
                        Spacer()
                        ShutterButton(camera: camera, size: 72)
                        Spacer()
                        FlipButton(camera: camera)
                    }
                    .padding(.horizontal, 28)
                }
                .frame(maxWidth: CameraOverlayLayout.bottomControlsMaxWidth)
                .padding(.bottom, insets.bottom + 8)
            }
            // Controls stay inside the safe area: at the bottom of the Duo outer display's side
            // strip the system took the flip button's touches (the system gesture won).
            .padding(.leading, insets.leading)
            .padding(.trailing, insets.trailing)
        }
    }
}

/// Side columns (a short wide screen): settings down the leading edge; flip · looks · shutter · last shot down the
/// trailing edge; lenses float at the bottom centre. All over the full-screen viewfinder.
struct SideColumnControls: View {
    let camera: CameraModel
    @Binding var showGallery: Bool
    let insets: EdgeInsets

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: insets.leading + 84)
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: insets.trailing + 140)
            }
            .allowsHitTesting(false)

            HStack(spacing: 0) {
                TopBarItems(camera: camera, axis: .vertical, showsTitles: false)
                    .frame(maxHeight: .infinity)
                    .padding(.leading, insets.leading + 6)
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    FlipButton(camera: camera, size: 44)
                    Spacer(minLength: 8)
                    LookStrip(camera: camera, axis: .vertical)
                    Spacer(minLength: 8)
                    ShutterButton(camera: camera, size: 72)
                    Spacer(minLength: 8)
                    LastShotButton(camera: camera, showGallery: $showGallery)
                }
                .frame(width: 96)
                .padding(.trailing, insets.trailing + 8)
            }
            .padding(.top, insets.top + 12)
            .padding(.bottom, insets.bottom + 12)

            VStack {
                Spacer()
                LensPills(camera: camera)
                    .padding(.bottom, insets.bottom + 14)
            }
            .padding(.leading, insets.leading + CameraOverlayLayout.sideLeading)
            .padding(.trailing, insets.trailing + CameraOverlayLayout.sideTrailing)
        }
    }
}

/// Reports the window scene's interface orientation (the mock camera picks a matching fixture;
/// the real camera rotates preview frames for the viewfinder layer's screen instead).
struct InterfaceOrientationReader: UIViewRepresentable {
    let onChange: @MainActor (ViewfinderOrientation) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    final class ReaderView: UIView {
        var onChange: (@MainActor (ViewfinderOrientation) -> Void)?
        private var last: ViewfinderOrientation?

        override func didMoveToWindow() { super.didMoveToWindow(); report() }
        override func layoutSubviews() { super.layoutSubviews(); report() }

        private func report() {
            guard let scene = window?.windowScene else { return }
            let o: ViewfinderOrientation? = switch scene.effectiveGeometry.interfaceOrientation {
            case .portrait: .portrait
            case .portraitUpsideDown: .portraitUpsideDown
            case .landscapeLeft: .landscapeLeft
            case .landscapeRight: .landscapeRight
            default: nil
            }
            guard let o, o != last else { return }
            last = o
            onChange?(o)
        }
    }
}

// MARK: - Tripod (Duo Seated: viewfinder above the fold, controls below)

@available(iOS 27.1, *)
struct TripodCameraLayout: View {
    @Environment(AppModel.self) private var app
    @Binding var showGallery: Bool

    var body: some View {
        let camera = app.camera
        ArrangementView {
            Viewfinder(camera: camera)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } secondary: {
            TripodControls(camera: camera, showGallery: $showGallery)
        }
        .arrangementViewStyle(.split)
    }
}

struct TripodControls: View {
    let camera: CameraModel
    @Binding var showGallery: Bool

    var body: some View {
        VStack(spacing: 16) {
            LookStrip(camera: camera, axis: .horizontal)
            HStack(spacing: 28) {
                TopBarItems(camera: camera, axis: .horizontal)
                LensPills(camera: camera)
            }
            HStack {
                LastShotButton(camera: camera, showGallery: $showGallery)
                Spacer()
                ShutterButton(camera: camera, size: 88)
                Spacer()
                FlipButton(camera: camera)
            }
            .padding(.horizontal, 28)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.chrome)
    }
}

// MARK: - Subject preview on the Duo's outer display

/// While shooting from the inner display, the outer display can mirror the graded live
/// preview for the subject, with its own shutter (SPEC §5.4). The system decides when the
/// accessory can be shown; the app decides whether it is (`subjectPreviewEnabled`, the Mirror
/// button). Volume buttons work too, while the camera is running.
struct SubjectPreviewAccessory: ViewModifier {
    let camera: CameraModel

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.sceneAccessory {
                CameraCaptureAccessory(isEnabled: Binding(get: { camera.subjectPreviewEnabled },
                                                          set: { camera.subjectPreviewEnabled = $0 })) {
                    SubjectPreview(camera: camera)
                }
                .onAvailabilityChange { available in camera.subjectPreviewAvailable = available }
            }
        } else {
            content
        }
    }
}

/// The outer display: the live look as a mirror, the countdown, and a shutter for rear-camera
/// selfies (the person in front of the outer display takes the photo).
struct SubjectPreview: View {
    let camera: CameraModel
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                PreviewView(frames: camera.frames, asMirror: true)   // a mirror for the person looking at it
                    .accessibilityLabel("Subject preview")
                if let n = camera.countdown {
                    Text("\(n)")
                        .font(.system(size: 120, weight: .thin, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .shadow(radius: 12)
                }
                VStack {
                    Spacer()
                    ShutterButton(camera: camera, size: 76)
                        .padding(.bottom, max(proxy.safeAreaInsets.bottom, 16) + 12)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .background(Color.black)
        .onCameraCaptureEvent(isEnabled: camera.settings.volumeButtonsCapture && camera.isRunning) { event in
            if event.phase == .ended { camera.captureEventPressed() }
        }
    }
}

/// `-layoutDebug` (Debug builds): container size, safe-area insets and reserved regions.
enum LayoutDebug {
    static let enabled = LaunchFlags.layoutDebug

    @MainActor static func overlay(_ proxy: GeometryProxy, kind: CameraLayoutKind) -> some View {
        var lines = [
            "size \(Int(proxy.size.width))×\(Int(proxy.size.height)) layout \(kind)",
            "safe t\(Int(proxy.safeAreaInsets.top)) l\(Int(proxy.safeAreaInsets.leading)) b\(Int(proxy.safeAreaInsets.bottom)) r\(Int(proxy.safeAreaInsets.trailing))",
        ]
        if #available(iOS 27.1, *) {
            for kindName in ["division", "occlusion"] {
                let k: ReservedRegion.Kind = kindName == "division" ? .division : .occlusion
                for r in proxy.reservedRegions(kind: k, options: .includeInactive) {
                    lines.append("\(kindName) \(r.isActive ? "on" : "off") \(Int(r.frame.minX)),\(Int(r.frame.minY)) \(Int(r.frame.width))×\(Int(r.frame.height))")
                }
            }
        }
        return Text(lines.joined(separator: "\n"))
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.yellow)
            .padding(6)
            .background(.black.opacity(0.7))
            .allowsHitTesting(false)
    }
}
