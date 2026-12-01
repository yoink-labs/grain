import SwiftUI

@main
struct CameraApp: App {
    @State private var model = AppModel()

    init() {
        CrashReporting.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .task { await model.start() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var showGallery = false

    var body: some View {
        @Bindable var camera = model.camera
        CameraScreen(showGallery: $showGallery)
            .adjustSheet(camera: camera)
            .sheet(isPresented: $camera.showSettings) { SettingsView() }
            .toastHost()
            .fullScreenCover(isPresented: $showGallery) {
                GalleryView().toastHost()
            }
            .fullScreenCover(isPresented: Binding(get: { !model.settings.onboardingDone },
                                                  set: { if !$0 { model.settings.onboardingDone = true } })) {
                OnboardingView()
            }
            // The camera runs while it's on screen: once onboarding has asked for access, and
            // not under the gallery and editor. Becoming active retries a start that failed
            // (e.g. access granted in Settings).
            .onChange(of: cameraWanted, initial: true) { syncCamera() }
            .onChange(of: scenePhase) { if scenePhase == .active { syncCamera() } }
            .onChange(of: camera.message) { _, message in
                guard let message else { return }
                model.show(ToastMessage(text: message))
                camera.message = nil
            }
    }

    private var cameraWanted: Bool { model.settings.onboardingDone && !showGallery }

    private func syncCamera() {
        model.camera.setWanted(cameraWanted)
    }
}

/// Shows `AppModel.toast` at the bottom of whatever screen is frontmost.
struct ToastHost: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast = model.toast {
                Toast(text: toast.text, actionTitle: toast.actionTitle, action: toast.action.map { action in
                    { action(); model.toast = nil }
                })
                .padding(.bottom, 120)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
            }
        }
        .animation(.smooth(duration: 0.3), value: model.toast?.id)
    }
}

extension View {
    func toastHost() -> some View { modifier(ToastHost()) }
}
