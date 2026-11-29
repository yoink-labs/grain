import CaptureKit
import DevelopCore
import SwiftUI

// MARK: - Viewfinder

struct Viewfinder: View {
    let camera: CameraModel
    @State private var focusPoint: CGPoint?
    @State private var locked = false
    @State private var dragStartEV: Double?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                PreviewView(frames: camera.frames, mirrored: camera.currentLens?.position == .front)
                if camera.showGrid { GridOverlay().allowsHitTesting(false) }
                if let p = focusPoint {
                    FocusReticle(locked: locked, ev: camera.exposureBias)
                        .position(p)
                        .allowsHitTesting(false)
                }
                VStack {
                    if locked { Pill(text: "AE/AF LOCK").padding(.top, 10) }
                    Spacer()
                    if let banner = camera.lookBanner {
                        Text(banner)
                            .font(.system(size: 22, weight: .light))
                            .tracking(2)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18).padding(.vertical, 8)
                            .background(.black.opacity(0.35), in: Capsule())
                            .transition(.opacity)
                            .padding(.bottom, 16)
                    }
                }
                .allowsHitTesting(false)
                if let n = camera.countdown {
                    Text("\(n)")
                        .font(.system(size: 96, weight: .ultraLight).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .allowsHitTesting(false)
                }
                Color.black.opacity(camera.flashOverlay ? 0.55 : 0)
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.12), value: camera.flashOverlay)
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { location in
                focusPoint = location
                locked = false
                camera.focus(at: normalised(location, proxy.size), lock: false)
            }
            .onLongPressGesture(minimumDuration: 0.5) {
                let p = focusPoint ?? CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                focusPoint = p
                locked = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                camera.focus(at: normalised(p, proxy.size), lock: true)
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

    private func normalised(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: p.x / max(size.width, 1), y: p.y / max(size.height, 1))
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
        HStack {
            TopBarItems(camera: camera, axis: .horizontal)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }
}

struct TopBarItems: View {
    @Bindable var camera: CameraModel
    let axis: Axis

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 8))
        layout {
            if camera.currentLens?.supportsFlash == true {
                Menu {
                    Picker("Flash", selection: Binding(get: { camera.flash }, set: { camera.setFlash($0) })) {
                        Text("Off").tag(FlashMode.off)
                        Text("Auto").tag(FlashMode.auto)
                        Text("On").tag(FlashMode.on)
                    }
                } label: {
                    BarIcon(symbol: camera.flash == .off ? "bolt.slash" : (camera.flash == .auto ? "bolt.badge.automatic" : "bolt.fill"),
                            title: "Flash", active: camera.flash != .off, showsTitle: axis == .vertical)
                }
                if axis == .horizontal { Spacer() }
            }
            Menu {
                Picker("Timer", selection: $camera.timer) {
                    Text("Off").tag(TimerSetting.off)
                    Text("3 s").tag(TimerSetting.three)
                    Text("10 s").tag(TimerSetting.ten)
                }
                Picker("Burst", selection: $camera.burst) {
                    Text("Single").tag(BurstSetting.off)
                    Text("Burst 3").tag(BurstSetting.three)
                    Text("Burst 5").tag(BurstSetting.five)
                }
            } label: {
                BarIcon(symbol: "timer", title: camera.timer == .off ? (camera.burst == .off ? "Timer" : "×\(camera.burst.rawValue)") : "\(camera.timer.rawValue)s",
                        active: camera.timer != .off || camera.burst != .off, showsTitle: true)
            }
            if axis == .horizontal { Spacer() }
            Menu {
                Picker("Aspect ratio", selection: $camera.aspect) {
                    ForEach(AspectRatio.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Grid", isOn: $camera.showGrid)
            } label: {
                BarIcon(symbol: "aspectratio", title: camera.aspect.rawValue, active: false, showsTitle: true)
            }
        }
    }
}

struct BarIcon: View {
    let symbol: String
    let title: String
    let active: Bool
    let showsTitle: Bool
    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 19, weight: .regular))
            if showsTitle { Text(title).font(.system(size: 10, weight: .medium).monospacedDigit()) }
        }
        .foregroundStyle(active ? Theme.accent : .white.opacity(0.85))
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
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
    var body: some View {
        Button {
            let front = camera.lenses.first { $0.position == .front }
            let wide = camera.lenses.first { $0.position == .back && $0.zoomFactor == 1 }
            if camera.currentLens?.position == .front { if let wide { camera.selectLens(wide.id) } }
            else if let front { camera.selectLens(front.id) }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 20))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 52, height: 52)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Switch camera")
    }
}

struct LastShotButton: View {
    let camera: CameraModel
    @Binding var showGallery: Bool
    var body: some View {
        Button { showGallery = true } label: {
            Group {
                if let thumb = camera.lastThumbnail {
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
                }
            }
            .padding(10)
        }
        .background(Theme.chrome)
        .accessibilityLabel("Recent photos")
    }
}
