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
                    let occlusions = OcclusionReader.regions(proxy)
                    let i = proxy.safeAreaInsets
                    CompactCameraLayout(showGallery: $showGallery,
                                        insets: EdgeInsets(top: OcclusionReader.topInset(insets: i, occlusions: occlusions),
                                                           leading: i.leading, bottom: i.bottom, trailing: i.trailing),
                                        occlusions: occlusions)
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

/// The whole screen is camera: the viewfinder fills it edge to edge when that crops the photo
/// only a little (Duo outer display, 3:2 and 16:9 on phones). Otherwise the photo frame sits at
/// full width over a blurred, darkened copy of the live feed. Never black bars.
///
/// When the screen reserves a side strip (the Duo outer display's status island and camera;
/// a phone held sideways), the controls move into a rail in that strip instead of a top bar.
struct CompactCameraLayout: View {
    @Environment(AppModel.self) private var app
    @Binding var showGallery: Bool
    /// Safe-area insets of the screen, and occlusions in full-screen coordinates.
    let insets: EdgeInsets
    let occlusions: [CGRect]

    var body: some View {
        let camera = app.camera
        GeometryReader { proxy in
            let full = proxy.size
            let frame = CompactFrame(screen: full, insets: insets, occlusions: occlusions, aspect: camera.aspect.value)

            ZStack(alignment: .topLeading) {
                Viewfinder(camera: camera, photoRect: frame.photo, chromeInsets: frame.chromeInsets)
                    .frame(width: full.width, height: full.height)

                if let rail = frame.rail {
                    LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: full.width - rail.minX + 60, height: full.height)
                        .offset(x: rail.minX - 60)
                        .allowsHitTesting(false)
                    CameraRail(camera: camera)
                        .frame(width: rail.width, height: rail.height)
                        .offset(x: rail.minX, y: rail.minY)
                } else if let top = frame.topBar {
                    LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(width: full.width, height: top.height + 28)
                        .allowsHitTesting(false)
                    TopBar(camera: camera)
                        .padding(.trailing, OcclusionReader.trailingClearance(occlusions: occlusions, inTopBand: top))
                        .frame(width: full.width, height: top.height - top.minY - insets.top)
                        .offset(y: insets.top)
                }

                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                    .frame(width: full.width, height: frame.controls.height + 36)
                    .offset(y: frame.controls.minY - 36)
                    .allowsHitTesting(false)
                Group {
                    if frame.rail != nil {
                        RailBottomControls(camera: camera, showGallery: $showGallery)
                    } else {
                        CompactControls(camera: camera, showGallery: $showGallery)
                    }
                }
                .padding(.bottom, insets.bottom)
                .frame(width: frame.controls.width, height: frame.controls.height)
                .offset(x: frame.controls.minX, y: frame.controls.minY)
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

/// Side rail (Duo outer display, phone held sideways): every setting, lenses and flip,
/// so the bottom only carries looks and the shutter.
struct CameraRail: View {
    let camera: CameraModel

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(showsTitles: true, spacing: 6)
            content(showsTitles: false, spacing: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func content(showsTitles: Bool, spacing: CGFloat) -> some View {
        VStack(spacing: spacing) {
            TopBarItems(camera: camera, axis: .vertical, showsTitles: showsTitles)
            Spacer(minLength: 10)
            LensPills(camera: camera, axis: .vertical)
            FlipButton(camera: camera, size: 44)
                .padding(.top, 6)
        }
        .padding(.vertical, 4)
    }
}

/// Bottom of the rail layout: looks above, last shot and shutter below.
struct RailBottomControls: View {
    let camera: CameraModel
    @Binding var showGallery: Bool
    var body: some View {
        VStack(spacing: 12) {
            LookStrip(camera: camera, axis: .horizontal)
            HStack {
                LastShotButton(camera: camera, showGallery: $showGallery)
                Spacer()
                ShutterButton(camera: camera, size: 72)
                Spacer()
                Color.clear.frame(width: 52, height: 52)
            }
            .padding(.horizontal, 24)
        }
        .padding(.bottom, 8)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// Geometry of the compact layout (pure; unit-tested).
struct CompactFrame: Equatable {
    /// The photo frame in screen points; extends past the screen when the viewfinder fills it.
    var photo: CGRect
    /// Top bar band (from the screen top), or nil in the rail layout.
    var topBar: CGRect?
    /// Side rail for controls, or nil.
    var rail: CGRect?
    /// Bottom controls band (including the bottom safe area).
    var controls: CGRect
    /// How much of each edge the chrome covers (for viewfinder badges).
    var chromeInsets: EdgeInsets

    static let topBarHeight: CGFloat = 52
    static let controlsHeight: CGFloat = 196
    static let railControlsHeight: CGFloat = 150
    /// A side safe inset at least this wide becomes the control rail.
    static let railMinInset: CGFloat = 44

    /// - Parameter aspect: long ÷ short edge of the photo.
    init(screen: CGSize, insets: EdgeInsets, occlusions: [CGRect] = [], aspect: Double) {
        let w = screen.width, h = screen.height
        let fill = PhotoFrame.fillRect(in: screen, aspect: aspect)
        let fills = PhotoFrame.hiddenFraction(area: screen, photo: fill) <= PhotoFrame.maxHiddenFraction

        if insets.trailing >= Self.railMinInset {
            // Rail in the reserved side strip, starting below anything occluding its top.
            let strip = CGRect(x: w - insets.trailing, y: 0, width: insets.trailing, height: h)
            let railTop = max(insets.top, occlusions.filter { $0.intersects(strip) }.map(\.maxY).max() ?? 0) + 6
            rail = CGRect(x: strip.minX, y: railTop, width: strip.width, height: h - insets.bottom - railTop)
            topBar = nil
            let controlsH = Self.railControlsHeight + insets.bottom
            controls = CGRect(x: 0, y: h - controlsH, width: strip.minX, height: controlsH)
            if fills {
                photo = fill
            } else {
                let area = CGSize(width: strip.minX, height: h)
                photo = PhotoFrame.fitRect(in: area, aspect: aspect)
            }
            chromeInsets = EdgeInsets(top: insets.top, leading: 0, bottom: controlsH, trailing: insets.trailing)
        } else {
            let top = CGRect(x: 0, y: 0, width: w, height: insets.top + Self.topBarHeight)
            topBar = top
            rail = nil
            let controlsH = Self.controlsHeight + insets.bottom
            controls = CGRect(x: 0, y: h - controlsH, width: w, height: controlsH)
            if fills {
                photo = fill
            } else {
                // Full width below the top bar; centred in the space between the bars when it fits.
                let fit = PhotoFrame.fitRect(in: CGSize(width: w, height: h), aspect: aspect)
                let room = controls.minY - top.maxY
                let y = fit.height <= room ? top.maxY + (room - fit.height) * 0.35 : min(top.maxY, h - fit.height)
                photo = CGRect(x: fit.minX, y: max(0, y), width: fit.width, height: fit.height)
            }
            chromeInsets = EdgeInsets(top: top.height, leading: 0, bottom: controlsH, trailing: 0)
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
