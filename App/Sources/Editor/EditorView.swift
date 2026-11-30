import CaptureKit
import DevelopCore
import SwiftUI

/// Non-destructive editor (SPEC §8.3). Changes save to the recipe as you go; Cancel undoes
/// everything since the editor opened.
struct EditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: EditorModel
    @State private var tool: Tool = .adjust
    @State private var comparing = false

    enum Tool: String, CaseIterable, Identifiable {
        case adjust = "Adjust", crop = "Crop"
        var id: Self { self }
    }

    init(photo: StoredPhoto) {
        _model = State(initialValue: EditorModel(photo: photo))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if model.recipe.hasNewerLook { lookUpdateRow }
            LookPicker(selection: model.recipe.look) { model.setLook($0) }
                .padding(.top, 12)
            controls
                .frame(height: 300)
        }
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(Theme.accent)
        .task {
            let photo = model.photo
            let app = self.app
            model.save = { recipe in await app.updateRecipe(photo, recipe) }
            await model.start()
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 18) {
            Button("Cancel") { Task { await model.cancel(); dismiss() } }
                .font(.system(size: 16))
            Spacer()
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!model.canUndo).accessibilityLabel("Undo")
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canRedo).accessibilityLabel("Redo")
            Menu {
                Button("Revert to original", role: .destructive) { withAnimation(.smooth) { model.revert() } }
                    .disabled(!model.isEdited)
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("More")
            Spacer()
            Button("Done") { Task { await model.finish(); dismiss() } }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .font(.system(size: 18))
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(height: 48)
    }

    // MARK: Preview

    private var preview: some View {
        ZStack {
            if let image = comparing ? (model.neutralImage ?? model.image) : model.image {
                Image(uiImage: image).resizable().scaledToFit()
                    .padding(.horizontal, 12)
            } else if model.failed {
                ContentUnavailableView("Can't open this file", systemImage: "exclamationmark.triangle",
                                       description: Text("The original couldn't be decoded."))
            }
            if model.loading && !model.failed { ProgressView().tint(.white) }
            VStack {
                Spacer()
                Text(comparing ? "ORIGINAL" : "HOLD TO COMPARE")
                    .trackedLabel(10, color: comparing ? Theme.accent : Theme.tertiaryText)
                    .padding(.bottom, 6)
            }
            .opacity(model.image == nil ? 0 : 1)
        }
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.15, maximumDistance: 30) {
        } onPressingChanged: { pressing in
            if pressing { Task { await model.prepareCompare(); comparing = true } } else { comparing = false }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photo, \(model.recipe.look.displayName)")
        .accessibilityAction(named: "Compare with original") {
            Task { await model.prepareCompare(); comparing.toggle() }
        }
    }

    private var lookUpdateRow: some View {
        HStack {
            Image(systemName: "sparkles").foregroundStyle(Theme.accent)
            Text("Updated \(model.recipe.look.displayName) look available").font(.system(size: 13))
            Spacer()
            Button("Use new version") { withAnimation(.smooth) { model.useNewLookVersion() } }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16).padding(.top, 8)
    }

    // MARK: Tools

    private var controls: some View {
        VStack(spacing: 16) {
            SegmentBar(selection: $tool, segments: Tool.allCases)
                .padding(.horizontal, 60)
            ScrollView {
                Group {
                    switch tool {
                    case .adjust:
                        AdjustPanel(adjustments: $model.recipe.adjustments,
                                    sharpen: $model.recipe.sharpen, noiseReduction: $model.recipe.noiseReduction)
                    case .crop:
                        CropTools(model: model)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, 14)
        .background(Theme.chrome)
    }
}

/// Cream / Punch / Night chips.
struct LookPicker: View {
    let selection: LookID
    let onSelect: (LookID) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(LookID.userFacing, id: \.self) { look in
                let selected = look == selection
                Button { onSelect(look) } label: {
                    Text(look.displayName)
                        .font(.system(size: 15, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .black : .white.opacity(0.75))
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.bottom, 12)
        .animation(.smooth(duration: 0.2), value: selection)
    }
}

private struct CropTools: View {
    @Bindable var model: EditorModel

    var body: some View {
        VStack(spacing: 20) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CropPreset.allCases) { preset in
                        let selected = model.cropPreset == preset
                        Button { withAnimation(.smooth) { model.applyCrop(preset) } } label: {
                            Text(preset.title)
                                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .black : .white.opacity(0.8))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            FineSlider(title: "Straighten", value: $model.straighten, range: -15...15, format: .degrees)
            HStack(spacing: 12) {
                tool("Rotate", "rotate.right") { model.rotate() }
                tool("Flip H", "arrow.left.and.right.righttriangle.left.righttriangle.right") { model.flipHorizontal() }
                tool("Flip V", "arrow.up.and.down.righttriangle.up.righttriangle.down") { model.flipVertical() }
            }
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.smooth) { action() } } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.system(size: 12))
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
