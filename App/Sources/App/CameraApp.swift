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
    @State private var showGallery = false

    var body: some View {
        CameraScreen(showGallery: $showGallery)
            .fullScreenCover(isPresented: $showGallery) {
                GalleryView()
            }
    }
}
