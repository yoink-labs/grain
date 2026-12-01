import AVFoundation
import CaptureKit
import DevelopCore
import SwiftUI

// MARK: - Viewfinder

struct Viewfinder: View {
    let camera: CameraModel
    /// Vertical band to centre a frame that can't fill the screen in (see `ViewfinderGeometry`).
    var band: ClosedRange<CGFloat>?
    /// Space taken by controls floating over the viewfinder, so pills and banners stay clear of it.
    var clearInsets = EdgeInsets()
    @State private var focusPoint: CGPoint?
    @State private var locked = false
    @State private var dragStartEV: Double?

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let geometry = ViewfinderGeometry(screen: proxy.size, frameAspect: camera.frameAspect,
                                              aspect: camera.aspect.value, band: band)
            let photo = geometry.photo
            let clear = CGRect(x: bounds.minX + clearInsets.leading, y: bounds.minY + clearInsets.top,
                               width: bounds.width - clearInsets.leading - clearInsets.trailing,
                               height: bounds.height - clearInsets.top - clearInsets.bottom).intersection(photo)
            ZStack(alignment: .topLeading) {
                PreviewView(frames: camera.frames, imageRect: geometry.image) { camera.setViewfinderLayer($0, inWindow: $1) }
                // Outside the photo: still live, but dimmed, because it won't be in the picture.
                OutsidePhotoMask(photo: photo)
                    .fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)
                Group {
                    if camera.showGrid { GridOverlay() }
                    if camera.settings.showLevel { LevelOverlay() }
                }
                .frame(width: photo.width, height: photo.height)
                .offset(x: photo.minX, y: photo.minY)
                .allowsHitTesting(false)
                if let p = focusPoint {
                    FocusReticle(locked: locked, ev: camera.exposureBias)
                        .position(p)
                        .allowsHitTesting(false)
                }
                if !clear.isNull {
                    ViewfinderBadges(camera: camera, locked: locked)
                        .frame(width: max(clear.width, 0), height: max(clear.height, 0))
                        .offset(x: clear.minX, y: clear.minY)
                }
                Color.black.opacity(camera.flashOverlay ? 0.55 : 0)
                    .frame(width: photo.width, height: photo.height)
                    .offset(x: photo.minX, y: photo.minY)
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.12), value: camera.flashOverlay)
                if camera.accessDenied {
                    CameraAccessCard()
                        .frame(width: bounds.width, height: bounds.height)
                }
                if LaunchFlags.previewDebug {
                    PreviewDebugOverlay(camera: camera, geometry: geometry)
                        .padding(.top, clearInsets.top + 8)
                        .padding(.leading, clearInsets.leading + 8)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onChange(of: geometry.crop, initial: true) { _, crop in camera.viewfinderCrop = crop }
            .onTapGesture { location in
                guard photo.contains(location) else { return }
                focusPoint = location
                locked = false
                camera.focus(at: normalised(location, geometry.image), lock: false)
            }
            .onLongPressGesture(minimumDuration: 0.5) {
                let p = focusPoint ?? CGPoint(x: photo.midX, y: photo.midY)
                focusPoint = p
                locked = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                camera.focus(at: normalised(p, geometry.image), lock: true)
            }
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { value in
                        let dx = value.translation.width, dy = value.translation.height
                        if focusPoint != nil, abs(dy) > abs(dx) {
                            // Vertical drag after a tap: exposure compensation.
                            let start = dragStartEV ?? camera.exposureBias
                            dragStartEV = start
                            camera.setExposureBias(min(3, max(-3, start - dy / 120)))
                        }
                    }
                    .onEnded { value in
                        defer { dragStartEV = nil }
                        let dx = value.translation.width, dy = value.translation.height
                        if dragStartEV == nil, abs(dx) > abs(dy), abs(dx) > 50 {
                            camera.cycleLook(by: dx < 0 ? 1 : -1)   // swipe to change look
                        }
                    }
            )
            .animation(.easeInOut(duration: 0.2), value: camera.lookBanner)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Viewfinder, \(camera.look.displayName)")
            .accessibilityHint("Double-tap to focus. Swipe left or right to change look.")
        }
    }

    /// View point → normalised camera-frame coordinates (0…1, top-left), as the capture source expects.
    private func normalised(_ p: CGPoint, _ frame: CGRect) -> CGPoint {
        CGPoint(x: min(max((p.x - frame.minX) / max(frame.width, 1), 0), 1),
                y: min(max((p.y - frame.minY) / max(frame.height, 1), 0), 1))
    }
}

/// The screen minus the photo (fill with even-odd).
private struct OutsidePhotoMask: Shape {
    let photo: CGRect
    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -2, dy: -2))
        path.addRect(photo)
        return path
    }
}

/// Camera access is off: say so instead of a black viewfinder. Restricted access (Screen Time,
/// device management) can't be changed from the app's Settings page, so there's no button.
private struct CameraAccessCard: View {
    private let restricted = AVCaptureDevice.authorizationStatus(for: .video) == .restricted

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.fill").font(.system(size: 28)).foregroundStyle(Theme.accent)
            Text(restricted ? "Camera is restricted" : "Camera access is off").font(.system(size: 17, weight: .semibold))
            Text(restricted ? "Camera use is limited on this iPhone by Screen Time or its administrator."
                            : "Allow camera access in Settings to take photos.")
                .font(.system(size: 14)).foregroundStyle(Theme.secondaryText)
            if !restricted {
                PrimaryButton(title: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .frame(width: 220)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(24)
    }
}

/// `-previewDebug` (Debug builds): why the viewfinder does or doesn't have frames.
private struct PreviewDebugOverlay: View {
    let camera: CameraModel
    let geometry: ViewfinderGeometry
    @State private var d: CaptureDiagnostics?
    @State private var r: (frames: Int, rendered: Int, detail: String) = (0, 0, "")

    var body: some View {
        let lines = [
            "session \(d.map { $0.sessionRunning ? "running" : "stopped" } ?? "?")\(d?.interrupted.map { " (\($0))" } ?? "")",
            "camera frames \(d?.framesDelivered ?? 0)  dropped \(d?.framesDropped ?? 0) \(d?.lastDropReason ?? "")",
            "last frame \(d?.lastFrameAge.map { String(format: "%.2fs ago", $0) } ?? "never")  \(Int(d?.bufferSize.width ?? 0))×\(Int(d?.bufferSize.height ?? 0))",
            "looked \(r.frames)  drawn \(r.rendered)  \(r.detail)",
            "recoveries \(d?.recoveries ?? 0)  \(d?.lastIssue ?? "")",
            "fills \(geometry.fills)  crop \(geometry.crop.map { String(format: "%.3f,%.3f %.3f×%.3f", $0.x, $0.y, $0.width, $0.height) } ?? "none")",
        ]
        Text(lines.joined(separator: "\n"))
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.yellow)
            .padding(6)
            .background(.black.opacity(0.7))
            .allowsHitTesting(false)
            .task {
                while !Task.isCancelled {
                    d = await camera.source.diagnostics()
                    r = camera.frames.counts
                    try? await Task.sleep(for: .seconds(1))
                }
            }
    }
}

/// Lock pill, EV reset pill, look banner and countdown, laid out inside the clear part of the photo.
private struct ViewfinderBadges: View {
    let camera: CameraModel
    let locked: Bool

    var body: some View {
        ZStack {
            VStack {
                HStack(spacing: 8) {
                    if locked { Pill(text: "AE/AF LOCK") }
                    Spacer(minLength: 0)
                    if camera.exposureBias != 0 {
                        Button { camera.setExposureBias(0) } label: {
                            Text(String(format: "%+.1f EV", camera.exposureBias))
                                .font(Theme.mono(12))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(.black.opacity(0.45), in: Capsule())
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Exposure \(String(format: "%+.1f", camera.exposureBias)). Reset")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
                Spacer()
                if let banner = camera.lookBanner {
                    Text(banner)
                        .font(.system(size: 22, weight: .light))
                        .tracking(2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(.black.opacity(0.35), in: Capsule())
                        .transition(.opacity)
                        .padding(.bottom, 12)
                        .allowsHitTesting(false)
                }
            }
            if let n = camera.countdown {
                Text("\(n)")
                    .font(.system(size: 96, weight: .ultraLight).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9))
                    .allowsHitTesting(false)
            }
        }
    }
}

struct FocusReticle: View {
    let locked: Bool
    let ev: Double
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3)
                .stroke(Theme.accent, lineWidth: 1.2)
                .frame(width: 72, height: 72)
            VStack(spacing: 2) {
                Image(systemName: "sun.max").font(.system(size: 13))
                if ev != 0 { Text(String(format: "%+.1f", ev)).font(.caption2.monospacedDigit()) }
            }
            .foregroundStyle(Theme.accent)
        }
        .offset(x: 14)
        .opacity(locked ? 1 : 0.9)
    }
}

struct GridOverlay: View {
    var body: some View {
        GeometryReader { p in
            Path { path in
                for i in 1...2 {
                    let x = p.size.width * CGFloat(i) / 3, y = p.size.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: p.size.height))
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: p.size.width, y: y))
                }
            }
            .stroke(.white.opacity(0.28), lineWidth: 0.5)
        }
    }
}

struct Pill: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(.black)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Theme.accent, in: Capsule())
    }
}

// MARK: - Top bar

struct TopBar: View {
    let camera: CameraModel
    var body: some View {
        TopBarItems(camera: camera, axis: .horizontal)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
    }
}

/// Night chip · flash · timer · aspect · Adjust · Settings (SPEC §4.1). Horizontal across the
/// top with the bottom bar, vertical down the leading edge with the side columns. iPhone Duo adds Mirror (the
/// subject preview on the outer display) while the system offers it.
struct TopBarItems: View {
    @Bindable var camera: CameraModel
    let axis: Axis
    /// Labels under the icons in vertical rails (dropped when the rail is short).
    var showsTitles = true

    var body: some View {
        let horizontal = axis == .horizontal
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 6))
        layout {
            if camera.showsNightChip {
                NightChip(camera: camera)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
            if camera.currentLens?.supportsFlash == true {
                Button { camera.setFlash(camera.flash.next) } label: {
                    BarIcon(symbol: camera.flash.symbol, title: camera.flash.title, active: camera.flash != .off, showsTitle: !horizontal && showsTitles)
                }
                .buttonStyle(.plain)
                .accessibilityValue(camera.flash.title)
            }
            if horizontal { Spacer(minLength: 4) }
            Menu {
                Picker("Timer", selection: $camera.timer) {
                    Text("Timer off").tag(TimerSetting.off)
                    Text("3 seconds").tag(TimerSetting.three)
                    Text("10 seconds").tag(TimerSetting.ten)
                }
                Section("Burst") {
                    Picker("Burst", selection: $camera.burst) {
                        Text("Single photo").tag(BurstSetting.off)
                        Text("Burst of 3").tag(BurstSetting.three)
                        Text("Burst of 5").tag(BurstSetting.five)
                    }
                }
            } label: {
                BarIcon(symbol: camera.burst == .off ? "timer" : "square.stack.3d.down.right",
                        title: timerTitle, active: camera.timer != .off || camera.burst != .off,
                        showsTitle: (!horizontal && showsTitles) || camera.timer != .off || camera.burst != .off)
            }
            Menu {
                Picker("Aspect ratio", selection: $camera.aspect) {
                    ForEach(AspectRatio.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Divider()
                Toggle("Grid", isOn: $camera.showGrid)
                Toggle("Level", isOn: Binding(get: { camera.settings.showLevel }, set: { camera.settings.showLevel = $0 }))
            } label: {
                BarIcon(symbol: "aspectratio", title: camera.aspect.rawValue, active: false, showsTitle: horizontal || showsTitles)
            }
            if horizontal { Spacer(minLength: 4) }
            Button { camera.showAdjust.toggle() } label: {
                BarIcon(symbol: "slider.horizontal.3", title: "Adjust", active: camera.showAdjust || camera.isModified, showsTitle: !horizontal && showsTitles)
                    .overlay(alignment: .topTrailing) {
                        if camera.isModified { Circle().fill(Theme.accent).frame(width: 6, height: 6).offset(x: -8, y: 8) }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityValue(camera.isModified ? "Modified" : "")
            .accessibilityIdentifier("adjust")
            if camera.subjectPreviewAvailable {
                Button { camera.subjectPreviewEnabled.toggle() } label: {
                    BarIcon(symbol: "person.crop.rectangle", title: camera.subjectPreviewEnabled ? "Mirror on" : "Mirror off",
                            active: camera.subjectPreviewEnabled, showsTitle: !horizontal && showsTitles)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Outer screen mirror")
                .accessibilityValue(camera.subjectPreviewEnabled ? "On" : "Off")
                .accessibilityIdentifier("subjectMirror")
            }
            Button { camera.showSettings = true } label: {
                BarIcon(symbol: "gearshape", title: "Settings", active: false, showsTitle: !horizontal && showsTitles)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings")
        }
        .animation(.smooth(duration: 0.3), value: camera.showsNightChip)
    }

    private var timerTitle: String {
        switch (camera.timer, camera.burst) {
        case (.off, .off): "Timer"
        case (.off, let b): "×\(b.rawValue)"
        case (let t, .off): "\(t.rawValue)s"
        case (let t, let b): "\(t.rawValue)s ×\(b.rawValue)"
        }
    }
}

/// Moon chip shown in low light, like the stock camera's Night button. Never switches by itself.
struct NightChip: View {
    let camera: CameraModel
    var body: some View {
        let on = camera.look == .night
        Button { camera.toggleNight() } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "moon.fill" : "moon")
                    .font(.system(size: 13, weight: .semibold))
                Text("Night").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(on ? .black : Theme.accent)
            .padding(.horizontal, 10).frame(height: 28)
            .background(on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.accent.opacity(0.14)), in: Capsule())
            .overlay(Capsule().stroke(Theme.accent.opacity(on ? 0 : 0.5), lineWidth: 0.5))
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Night look on" : "Low light. Switch to Night look")
        .accessibilityIdentifier("nightChip")
    }
}

extension FlashMode {
    var next: FlashMode { switch self { case .off: .auto; case .auto: .on; case .on: .off } }
    var symbol: String { switch self { case .off: "bolt.slash"; case .auto: "bolt.badge.automatic"; case .on: "bolt.fill" } }
    var title: String { switch self { case .off: "Flash off"; case .auto: "Auto"; case .on: "Flash on" } }
}

struct BarIcon: View {
    let symbol: String
    let title: String
    let active: Bool
    let showsTitle: Bool
    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 18, weight: .regular))
                .frame(height: 22)
            if showsTitle {
                Text(title).font(.system(size: 10, weight: .medium).monospacedDigit()).lineLimit(1)
            }
        }
        .foregroundStyle(active ? Theme.accent : .white.opacity(0.88))
        .frame(minWidth: 46, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

// MARK: - Look strip

struct LookStrip: View {
    let camera: CameraModel
    let axis: Axis

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 30)) : AnyLayout(VStackLayout(spacing: 6))
        layout {
            ForEach(LookID.userFacing, id: \.self) { look in
                Button {
                    camera.select(look)
                } label: {
                    VStack(spacing: 5) {
                        Text(look.displayName)
                            .font(.system(size: 15, weight: look == camera.look ? .semibold : .regular))
                            .tracking(0.6)
                        Circle().frame(width: 4, height: 4).opacity(look == camera.look ? 1 : 0)
                    }
                    .foregroundStyle(look == camera.look ? Theme.accent : .white.opacity(0.6))
                    .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(look == camera.look ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Look")
        .accessibilityAdjustableAction { direction in
            camera.cycleLook(by: direction == .increment ? 1 : -1)
        }
    }
}

// MARK: - Lens, shutter, thumbnails

struct LensPills: View {
    let camera: CameraModel

    var body: some View {
        let back = camera.lenses.filter { $0.position == .back }
        HStack(spacing: 4) {
            ForEach(back) { lens in
                let selected = lens.id == camera.lensID
                Button { camera.selectLens(lens.id) } label: {
                    Text(lens.label)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(selected ? Theme.accent : .white.opacity(0.8))
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(selected ? 0.16 : 0.08), in: Circle())
                        .tapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Lens \(lens.label)\(lens.supportsRAW ? "" : ", no RAW")")
            }
        }
    }
}

struct ShutterButton: View {
    let camera: CameraModel
    let size: CGFloat

    var body: some View {
        Button { camera.shutterPressed() } label: {
            ZStack {
                Circle().stroke(.white.opacity(0.9), lineWidth: 3)
                Circle().fill(.white).padding(6)
                    .scaleEffect(camera.isCapturing ? 0.86 : 1)
                if let n = camera.countdown {
                    Text("\(n)").font(.system(size: size * 0.32, weight: .medium).monospacedDigit()).foregroundStyle(.black)
                }
            }
            .frame(width: size, height: size)
            .animation(.easeOut(duration: 0.12), value: camera.isCapturing)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(camera.countdown == nil ? "Take photo" : "Cancel timer")
        .accessibilityIdentifier("shutter")
    }
}

struct FlipButton: View {
    let camera: CameraModel
    var size: CGFloat = 52
    var body: some View {
        Button {
            let front = camera.lenses.first { $0.position == .front }
            let wide = camera.lenses.first { $0.position == .back && $0.zoomFactor == 1 }
            if camera.currentLens?.position == .front { if let wide { camera.selectLens(wide.id) } }
            else if let front { camera.selectLens(front.id) }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: size * 0.38))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: size, height: size)
                .background(.white.opacity(0.1), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Switch camera")
    }
}

struct LastShotButton: View {
    @Environment(AppModel.self) private var app
    let camera: CameraModel
    @Binding var showGallery: Bool
    var body: some View {
        Button { showGallery = true } label: {
            Group {
                if let thumb = camera.lastThumbnail ?? app.photos.first.flatMap({ app.thumbnails[$0.id] }) {
                    Image(uiImage: thumb).resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.08)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.35), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.35), radius: 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photos")
        .accessibilityIdentifier("gallery")
    }
}
