import CaptureKit
import DevelopCore
import SwiftUI

struct CameraScreen: View {
    @Environment(AppModel.self) private var app
    @Binding var showGallery: Bool

    var body: some View {
        GeometryReader { proxy in
            let kind = CameraLayoutKind.choose(size: proxy.size, fold: FoldReader.activeFold(proxy))
            ZStack {
                Theme.background.ignoresSafeArea()
                switch kind {
                case .compact:
                    CompactCameraLayout(showGallery: $showGallery, insets: proxy.safeAreaInsets,
                                        occlusions: OcclusionReader.regions(proxy))
                        .ignoresSafeArea()
                case .wide: WideCameraLayout(showGallery: $showGallery)
                case .tripod: TripodCameraLayout(showGallery: $showGallery)
                }
            }
            .animation(.smooth(duration: 0.35), value: kind)
            .overlay(alignment: .center) {
                if LayoutDebug.enabled { LayoutDebug.overlay(proxy, kind: kind) }
            }
        }
        .modifier(SubjectPreviewAccessory(camera: app.camera))
        .statusBarHidden()
    }
}

// MARK: - Compact (iPhone, Duo closed / Standing)

/// Full-width viewfinder; controls below it when they fit, otherwise overlaid on a scrim.
/// Lays out against the whole screen and keeps clear only of real occlusions (e.g. the Duo
/// outer display's corner camera), instead of the coarse safe area that would letterbox us.
struct CompactCameraLayout: View {
    @Environment(AppModel.self) private var app
    @Binding var showGallery: Bool
    /// Safe-area insets of the screen, and occlusions in full-screen coordinates.
    let insets: EdgeInsets
    let occlusions: [CGRect]

    static let topBarHeight: CGFloat = 48
    static let controlsHeight: CGFloat = 196

    var body: some View {
        let camera = app.camera
        GeometryReader { proxy in
            let full = proxy.size
            let frame = CompactFrame(screen: full, safeTop: OcclusionReader.topInset(insets: insets, occlusions: occlusions),
                                     safeBottom: insets.bottom, aspect: camera.aspect.value,
                                     topBar: Self.topBarHeight, controls: Self.controlsHeight)
            let trailingClear = OcclusionReader.trailingClearance(occlusions: occlusions, inTopBand: frame.topBarRect)

            ZStack(alignment: .top) {
                Viewfinder(camera: camera)
                    .frame(width: frame.viewfinder.width, height: frame.viewfinder.height)
                    .position(x: frame.viewfinder.midX, y: frame.viewfinder.midY)

                TopBar(camera: camera)
                    .padding(.trailing, trailingClear)
                    .frame(width: full.width, height: frame.topBarRect.height)
                    .background(frame.overlaysTop ? AnyShapeStyle(LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(Color.black))
                    .position(x: full.width / 2, y: frame.topBarRect.midY)

                CompactControls(camera: camera, showGallery: $showGallery)
                    .padding(.bottom, insets.bottom)
                    .frame(width: full.width, height: frame.controlsRect.height)
                    .background(frame.overlaysBottom ? AnyShapeStyle(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(Color.black))
                    .position(x: full.width / 2, y: frame.controlsRect.midY)
            }
            .frame(width: full.width, height: full.height)
        }
    }
}

struct CompactControls: View {
    let camera: CameraModel
    @Binding var showGallery: Bool
    var body: some View {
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
        .padding(.bottom, 8)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// Geometry of the compact layout (pure; unit-tested).
struct CompactFrame: Equatable {
    var viewfinder: CGRect
    var topBarRect: CGRect
    var controlsRect: CGRect
    var overlaysTop: Bool
    var overlaysBottom: Bool

    /// - Parameter aspect: long ÷ short edge of the photo; the phone is upright so the frame is portrait.
    init(screen: CGSize, safeTop: CGFloat, safeBottom: CGFloat, aspect: Double, topBar: CGFloat, controls: CGFloat) {
        let w = screen.width, h = screen.height
        let vfH = min(w * CGFloat(aspect), h)
        let vfW = vfH / CGFloat(aspect)
        let top = safeTop + topBar
        let bottom = controls + safeBottom
        topBarRect = CGRect(x: 0, y: 0, width: w, height: top)
        controlsRect = CGRect(x: 0, y: h - bottom, width: w, height: bottom)
        if top + vfH + bottom <= h {
            // Everything fits: stack, centring the spare space around the viewfinder.
            let spare = h - top - vfH - bottom
            viewfinder = CGRect(x: (w - vfW) / 2, y: top + spare * 0.35, width: vfW, height: vfH)
            overlaysTop = false; overlaysBottom = false
        } else if top + vfH <= h - 64 {
            // Viewfinder below the top bar; controls overlap its lower part.
            viewfinder = CGRect(x: (w - vfW) / 2, y: top, width: vfW, height: vfH)
            overlaysTop = false; overlaysBottom = true
        } else {
            // Short screens (Duo outer display): full-bleed viewfinder, both bars overlaid.
            viewfinder = CGRect(x: (w - vfW) / 2, y: max(0, (h - vfH) / 2), width: vfW, height: vfH)
            overlaysTop = true; overlaysBottom = true
        }
    }
}

/// Camera cutouts and other occlusions (iOS 27.1 reserved regions), in this view's coordinates.
enum OcclusionReader {
    /// Active occlusions in full-screen coordinates (the proxy reports them relative to its safe area).
    static func regions(_ proxy: GeometryProxy) -> [CGRect] {
        if #available(iOS 27.1, *) {
            let i = proxy.safeAreaInsets
            return proxy.reservedRegions(kind: .occlusion).filter(\.isActive)
                .map { $0.frame.offsetBy(dx: i.leading, dy: i.top) }
        }
        return []
    }

    /// Top inset to respect. With occlusion info, only what the occlusions need (side cutouts
    /// don't push everything down); otherwise the system's top safe inset.
    static func topInset(insets: EdgeInsets, occlusions: [CGRect]) -> CGFloat {
        occlusions.isEmpty ? insets.top : min(insets.top, occlusions.map(\.maxY).min() ?? insets.top)
    }

    /// How far the top bar's trailing items must stay from the right edge to avoid an occlusion.
    static func trailingClearance(occlusions: [CGRect], inTopBand band: CGRect) -> CGFloat {
        let screenWidth = band.width
        return occlusions.filter { $0.intersects(band) && $0.midX > screenWidth / 2 }
            .map { screenWidth - $0.minX + 4 }
            .max() ?? 0
    }
}

// MARK: - Wide (Duo open, iPad)

struct WideCameraLayout: View {
    @Environment(AppModel.self) private var app
    @Binding var showGallery: Bool

    var body: some View {
        let camera = app.camera
        HStack(spacing: 0) {
            if !app.photos.isEmpty {
                Filmstrip(axis: .vertical, showGallery: $showGallery)
                    .frame(width: 84)
                    .transition(.move(edge: .leading))
            }
            Viewfinder(camera: camera)
                .aspectRatio(camera.aspect.value, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 12)
            ControlRail(camera: camera, showGallery: $showGallery)
                .frame(width: 104)
        }
    }
}

struct ControlRail: View {
    let camera: CameraModel
    @Binding var showGallery: Bool

    var body: some View {
        VStack(spacing: 14) {
            TopBarItems(camera: camera, axis: .vertical)
            Spacer(minLength: 4)
            LookStrip(camera: camera, axis: .vertical)
            Spacer(minLength: 4)
            ShutterButton(camera: camera, size: 72)
            LensPills(camera: camera, axis: .horizontal)
            FlipButton(camera: camera)
        }
        .padding(.vertical, 14)
        .frame(maxHeight: .infinity)
        .background(Theme.chrome)
    }
}

// MARK: - Tripod (Duo Seated: viewfinder above the fold, controls below)

struct TripodCameraLayout: View {
    @Environment(AppModel.self) private var app
    @Binding var showGallery: Bool

    var body: some View {
        let camera = app.camera
        if #available(iOS 27.1, *) {
            ArrangementView {
                Viewfinder(camera: camera)
                    .aspectRatio(camera.aspect.value, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } secondary: {
                TripodControls(camera: camera, showGallery: $showGallery)
            }
            .arrangementViewStyle(.split)
        } else {
            CompactCameraLayout(showGallery: $showGallery, insets: EdgeInsets(), occlusions: [])
        }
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
            ShutterButton(camera: camera, size: 88)
            Filmstrip(axis: .horizontal, showGallery: $showGallery)
                .frame(height: 72)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.chrome)
    }
}

// MARK: - Subject preview on the Duo's outer display

/// While shooting from the inner display, the outer display shows the subject the graded
/// live preview (SPEC §5.4). The system decides when the accessory is presented.
struct SubjectPreviewAccessory: ViewModifier {
    let camera: CameraModel

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.sceneAccessory {
                CameraCaptureAccessory(isEnabled: Binding(get: { camera.subjectPreviewEnabled },
                                                          set: { camera.subjectPreviewEnabled = $0 })) {
                    SubjectPreview(camera: camera)
                }
            }
        } else {
            content
        }
    }
}

struct SubjectPreview: View {
    let camera: CameraModel
    var body: some View {
        ZStack {
            PreviewView(frames: camera.frames, mirrored: true)
            if let n = camera.countdown {
                Text("\(n)")
                    .font(.system(size: 120, weight: .thin, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(radius: 12)
            }
        }
        .ignoresSafeArea()
        .accessibilityLabel("Subject preview")
    }
}

/// `-layoutDebug` launch argument: shows container size, safe-area insets and reserved regions.
enum LayoutDebug {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-layoutDebug")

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
