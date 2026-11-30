import DevelopCore
import SwiftUI

/// Half-height sheet over the camera's controls; the live viewfinder above shows every change
/// (SPEC §4.4). Adjustments are per look and copied into each new photo's recipe.
struct AdjustSheet: View {
    @Bindable var camera: CameraModel

    var body: some View {
        VStack(spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Adjust").trackedLabel()
                    HStack(spacing: 6) {
                        Text(camera.look.displayName).font(.system(size: 20, weight: .semibold))
                        if camera.isModified {
                            Text("adjusted").font(.system(size: 13)).foregroundStyle(Theme.accent)
                        }
                    }
                }
                Spacer()
                Button("Reset") { withAnimation(.smooth) { camera.resetAdjustments() } }
                    .font(.system(size: 15))
                    .foregroundStyle(camera.isModified ? .white : Theme.tertiaryText)
                    .disabled(!camera.isModified)
                    .padding(.trailing, 12)
                Button("Done") { camera.showAdjust = false }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            AdjustPanel(adjustments: $camera.currentAdjustments, sharpen: $camera.sharpen, noiseReduction: $camera.noiseReduction)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .foregroundStyle(.white)
        .tint(Theme.accent)
    }
}

extension View {
    /// Presents the Adjust sheet with the camera still usable behind it.
    func adjustSheet(camera: CameraModel) -> some View {
        sheet(isPresented: Binding(get: { camera.showAdjust }, set: { camera.showAdjust = $0 })) {
            AdjustSheet(camera: camera)
                .presentationDetents([.height(420)])
                .presentationBackgroundInteraction(.enabled(upThrough: .height(420)))
                .presentationBackground(Theme.surface)
                .presentationCornerRadius(28)
                .presentationDragIndicator(.visible)
                .environment(\.colorScheme, .dark)
                .statusBarHidden()
        }
    }
}
