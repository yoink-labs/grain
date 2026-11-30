import CaptureKit
import DevelopCore
import SwiftUI

// MARK: - Viewfinder

struct Viewfinder: View {
    let camera: CameraModel
    /// The photo's frame in this view's coordinates. nil = chosen by `PhotoFrame.rect`
    /// (fills the view when that crops little, otherwise fits with an ambient backdrop).
    var photoRect: CGRect?
    /// Space taken by chrome drawn over the viewfinder, so pills and banners stay clear of it.
    var chromeInsets = EdgeInsets()
    @State private var focusPoint: CGPoint?
    @State private var locked = false
    @State private var dragStartEV: Double?

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let photo = photoRect ?? PhotoFrame.rect(in: proxy.size, aspect: camera.aspect.value)
            let visible = photo.intersection(bounds)
            let clear = CGRect(x: bounds.minX + chromeInsets.leading, y: bounds.minY + chromeInsets.top,
                               width: bounds.width - chromeInsets.leading - chromeInsets.trailing,
                               height: bounds.height - chromeInsets.top - chromeInsets.bottom).intersection(visible)
            ZStack(alignment: .topLeading) {
                PreviewView(frames: camera.frames, mirrored: camera.currentLens?.position == .front, photoRect: photo)
                Group {
                    if camera.showGrid { GridOverlay() }
                    if camera.settings.showLevel { LevelOverlay() }
                }
                .frame(width: visible.width, height: visible.height)
                .offset(x: visible.minX, y: visible.minY)
                .allowsHitTesting(false)
                if let p = focusPoint {
                    FocusReticle(locked: locked, ev: camera.exposureBias)
                        .position(p)
                        .allowsHitTesting(false)
                }
                ViewfinderBadges(camera: camera, locked: locked)
                    .frame(width: max(clear.width, 0), height: max(clear.height, 0))
                    .offset(x: clear.minX, y: clear.minY)
                Color.black.opacity(camera.flashOverlay ? 0.55 : 0)
                    .frame(width: visible.width, height: visible.height)
                    .offset(x: visible.minX, y: visible.minY)
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.12), value: camera.flashOverlay)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard visible.contains(location) else { return }
                focusPoint = location
                locked = false
                camera.focus(at: normalised(location, photo), lock: false)
            }
            .onLongPressGesture(minimumDuration: 0.5) {
                let p = focusPoint ?? CGPoint(x: visible.midX, y: visible.midY)
                focusPoint = p
                locked = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                camera.focus(at: normalised(p, photo), lock: true)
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

    /// View point → normalised photo coordinates (0…1, top-left), as the capture source expects.
    private func normalised(_ p: CGPoint, _ photo: CGRect) -> CGPoint {
        CGPoint(x: min(max((p.x - photo.minX) / max(photo.width, 1), 0), 1),
                y: min(max((p.y - photo.minY) / max(photo.height, 1), 0), 1))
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

/// Where the photo frame sits inside a viewfinder area (pure; unit-tested).
enum PhotoFrame {
    /// Fill the area when that hides at most this fraction of the photo; otherwise fit it.
    static let maxHiddenFraction = 0.2

    /// The frame follows the area's orientation (portrait area → portrait photo).
    /// - Parameter aspect: long ÷ short edge of the photo.
    static func rect(in area: CGSize, aspect: Double) -> CGRect {
        let fill = fillRect(in: area, aspect: aspect)
        return hiddenFraction(area: area, photo: fill) <= maxHiddenFraction ? fill : fitRect(in: area, aspect: aspect)
    }

    static func photoSize(in area: CGSize, aspect: Double) -> CGSize {
        area.height >= area.width ? CGSize(width: 1, height: aspect) : CGSize(width: aspect, height: 1)
    }

    static func fillRect(in area: CGSize, aspect: Double) -> CGRect {
        let p = photoSize(in: area, aspect: aspect)
        let s = max(area.width / p.width, area.height / p.height)
        let size = CGSize(width: p.width * s, height: p.height * s)
        return CGRect(x: (area.width - size.width) / 2, y: (area.height - size.height) / 2, width: size.width, height: size.height)
    }

    static func fitRect(in area: CGSize, aspect: Double) -> CGRect {
        let p = photoSize(in: area, aspect: aspect)
        let s = min(area.width / p.width, area.height / p.height)
        let size = CGSize(width: p.width * s, height: p.height * s)
        return CGRect(x: (area.width - size.width) / 2, y: (area.height - size.height) / 2, width: size.width, height: size.height)
    }

    static func hiddenFraction(area: CGSize, photo: CGRect) -> Double {
        let visible = photo.intersection(CGRect(origin: .zero, size: area))
        guard photo.width > 0, photo.height > 0, !visible.isNull else { return 1 }
        return 1 - (visible.width * visible.height) / (photo.width * photo.height)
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

/// Flash · Night chip · timer · aspect · Adjust · Settings (SPEC §4.1). Horizontal on phones,
/// vertical in the wide layout's rail.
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
                        title: timerTitle, active: camera.timer != .off || camera.burst != .off, showsTitle: horizontal || showsTitles)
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
    var axis: Axis = .horizontal

    var body: some View {
        let back = camera.lenses.filter { $0.position == .back }
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
        layout {
            ForEach(back) { lens in
                let selected = lens.id == camera.lensID
                Button { camera.selectLens(lens.id) } label: {
                    Text(lens.label)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(selected ? Theme.accent : .white.opacity(0.8))
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(selected ? 0.16 : 0.08), in: Circle())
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
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.25), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photos")
        .accessibilityIdentifier("gallery")
    }
}

struct Filmstrip: View {
    @Environment(AppModel.self) private var app
    let axis: Axis
    @Binding var showGallery: Bool

    var body: some View {
        ScrollView(axis == .horizontal ? .horizontal : .vertical, showsIndicators: false) {
            let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
            layout {
                ForEach(app.photos.prefix(12)) { photo in
                    Button { showGallery = true } label: {
                        Group {
                            if let thumb = app.thumbnails[photo.id] {
                                Image(uiImage: thumb).resizable().scaledToFill()
                            } else {
                                Color.white.opacity(0.06)
                            }
                        }
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photos")
                    .accessibilityIdentifier("gallery")
                }
            }
            .padding(10)
        }
        .background(Theme.chrome)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent photos")
    }
}
