import AVFoundation
import DevelopCore
import Photos
import SwiftUI

/// First launch (SPEC §13): the looks, camera access, then the optional auto-save offer.
struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    @State private var step: Step = .looks
    @State private var cameraDenied = false

    enum Step { case looks, autoSave }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch step {
            case .looks: looks.transition(.opacity)
            case .autoSave: autoSave.transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .animation(.smooth(duration: 0.35), value: step)
        .animation(.smooth(duration: 0.35), value: cameraDenied)
        .statusBarHidden()
    }

    // MARK: Screen 1

    private var looks: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 24)
            Text(AppBrand.displayName)
                .font(.system(size: 44, weight: .light))
                .tracking(1)
            Text("Shoot RAW. Develop it like film.")
                .font(.system(size: 17))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 6)

            HStack(alignment: .top, spacing: 8) {
                ForEach(LookID.userFacing, id: \.self) { look in
                    LookSample(look: look)
                }
            }
            .padding(.top, 32)

            VStack(alignment: .leading, spacing: 14) {
                Feature(symbol: "camera.aperture", text: "Every shot is a RAW original you keep, so you can change the look later.")
                Feature(symbol: "eye", text: "What you see in the viewfinder is the look you get.")
                Feature(symbol: "lock", text: "No account, no ads. Your photos never leave your iPhone.")
            }
            .padding(.top, 32)

            Spacer(minLength: 24)

            if cameraDenied {
                deniedCard
            } else {
                PrimaryButton(title: "Continue") { Task { await requestCamera() } }
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .frame(maxWidth: 560)
    }

    private var deniedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Camera access is off").font(.system(size: 17, weight: .semibold))
            Text("\(AppBrand.displayName) needs the camera to take photos. You can still browse and edit photos you import.")
                .font(.system(size: 15)).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 12) {
                PrimaryButton(title: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("Not now") { step = .autoSave }
                    .font(.system(size: 16)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12)
            }
        }
        .padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func requestCamera() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: step = .autoSave
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .video) { step = .autoSave } else { cameraDenied = true }
        default:
            #if targetEnvironment(simulator)
            step = .autoSave   // The Simulator has no camera; the mock source needs no permission.
            #else
            cameraDenied = true
            #endif
        }
    }

    // MARK: Screen 2

    private var autoSave: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Image(systemName: "photo.stack")
                .font(.system(size: 44, weight: .thin))
                .foregroundStyle(Theme.accent)
            Text("Save finished photos to your library automatically?")
                .font(.system(size: 28, weight: .light))
                .padding(.top, 20)
            Text("Developed photos go to Photos as you shoot. Your RAW originals stay in \(AppBrand.displayName), where you can change the look any time. You can change this in Settings.")
                .font(.system(size: 16))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 12)
            Spacer()
            PrimaryButton(title: "Turn on") { Task { await enableAutoSave() } }
            Button("Not now") { finish() }
                .font(.system(size: 16))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .padding(.top, 6)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .frame(maxWidth: 560)
    }

    private func enableAutoSave() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        app.settings.autoExport = status == .authorized || status == .limited
        finish()
    }

    private func finish() { app.settings.onboardingDone = true }
}

private struct LookSample: View {
    let look: LookID

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(3.0 / 4, contentMode: .fit)
                .overlay {
                    if let image = UIImage(named: "onboarding-\(look.rawValue).jpg") {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Theme.surface
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(look.displayName).font(.system(size: 14, weight: .semibold))
            Text(look.tagline).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Feature: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(Theme.accent)
                .frame(width: 24)
            Text(text).font(.system(size: 15)).foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct PrimaryButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

extension LookID {
    /// One-line description for onboarding.
    var tagline: String {
        switch self {
        case .cream: "Soft and warm"
        case .punch: "Rich colour"
        case .night: "Clean nights"
        case .neutral: "Natural"
        }
    }
}
