import CaptureKit
import DevelopCore
import SwiftUI

/// Non-destructive editor (SPEC §8.3). Changes save to the recipe as you go; Cancel undoes
/// everything since the editor opened.
struct EditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var model: EditorModel
    @State private var tool: Tool = .adjust
    @State private var comparing = false
    /// Finger down on the photo (compare shows only while it stays down).
    @State private var pressing = false

    enum Tool: String, CaseIterable, Identifiable {
        case adjust = "Adjust", crop = "Crop"
        var id: Self { self }
    }

    init(photo: StoredPhoto) {
        _model = State(initialValue: EditorModel(photo: photo))
    }

    /// Below this height the tools collapse to one slider at a time (Duo outer display).
    static let compactHeight: CGFloat = 760

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < Self.compactHeight
            // A reserved side strip (Duo outer display) holds the editor's actions.
            let usesRail = proxy.safeAreaInsets.trailing >= CompactFrame.railMinInset
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if !usesRail { topBar }
                    preview
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if model.recipe.hasNewerLook { lookUpdateRow }
                    LookPicker(selection: model.recipe.look) { model.setLook($0) }
                        .padding(.top, compact ? 3 : 7)
                    controls(compact: compact)
                }
                if usesRail {
                    actionRail
                        .frame(width: proxy.safeAreaInsets.trailing)
                        .padding(.top, railTop(proxy))
                        .padding(.bottom, proxy.safeAreaInsets.bottom)
                }
            }
            .padding(.trailing, usesRail ? -proxy.safeAreaInsets.trailing : 0)
            .task {
                let photo = model.photo
                let app = self.app, store = app.store
                model.save = { recipe in await app.updateRecipe(photo, recipe) }
                model.saveDraft = { recipe in try? await store.updateRecipe(photo.id, recipe) }
                let i = proxy.safeAreaInsets
                let longest = max(proxy.size.width + i.leading + i.trailing, proxy.size.height + i.top + i.bottom)
                await model.start(previewDimension: EditorModel.previewDimension(longestEdge: longest, scale: displayScale))
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(Theme.accent)
        .statusBarHidden()
    }

    /// Leave at once; the recipe is written (and the library re-rendered) after the editor closes.
    private func done() {
        Task { await model.finish() }
        dismiss()
    }

    private func cancel() {
        Task { await model.cancel() }
        dismiss()
    }

    /// Top of the side rail, below anything occluding the strip (in safe-area coordinates).
    private func railTop(_ proxy: GeometryProxy) -> CGFloat {
        let i = proxy.safeAreaInsets
        let strip = CGRect(x: i.leading + proxy.size.width, y: 0, width: i.trailing, height: proxy.size.height + i.top + i.bottom)
        let bottom = OcclusionReader.regions(proxy).filter { $0.intersects(strip) }.map(\.maxY).max() ?? 0
        return max(0, bottom - i.top) + 8
    }

    // MARK: Top bar / rail

    private var topBar: some View {
        HStack(spacing: 18) {
            Button(action: cancel) { Text("Cancel").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                .font(.system(size: 16))
            Spacer()
            undoRedo
            moreMenu
            Spacer()
            Button(action: done) { Text("Done").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .font(.system(size: 18))
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(height: 48)
    }

    /// Vertical actions in the Duo outer display's side strip, so the photo gets the height.
    private var actionRail: some View {
        VStack(spacing: 14) {
            Button(action: done) {
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(Theme.accent, in: Circle())
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Done")
            VStack(spacing: 14) { undoRedo }
                .font(.system(size: 18))
            moreMenu.font(.system(size: 18))
            Spacer()
            Button(action: cancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.1), in: Circle())
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Cancel")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    @ViewBuilder private var undoRedo: some View {
        Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44).contentShape(Rectangle()) }
            .disabled(!model.canUndo).opacity(model.canUndo ? 1 : 0.35).accessibilityLabel("Undo")
        Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44).contentShape(Rectangle()) }
            .disabled(!model.canRedo).opacity(model.canRedo ? 1 : 0.35).accessibilityLabel("Redo")
    }

    private var moreMenu: some View {
        Menu {
            Button("Revert to original", role: .destructive) { withAnimation(.smooth) { model.revert() } }
                .disabled(!model.isEdited)
        } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).contentShape(Rectangle()) }
        .accessibilityLabel("More")
    }

    // MARK: Preview

    private var preview: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                if let image = comparing ? (model.neutralImage ?? model.image) : model.image {
                    // Compare is on the photo only, so it never competes with the controls.
                    Image(uiImage: image).resizable().scaledToFit()
                        .contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration: 0.15, maximumDistance: 30) {
                        } onPressingChanged: { isPressing in
                            pressing = isPressing
                            // Show the original only if the finger is still down once it's ready
                            // (a quick tap used to leave the editor stuck on "Original").
                            if isPressing { Task { await model.prepareCompare(); comparing = pressing } } else { comparing = false }
                        }
                } else if model.failed {
                    ContentUnavailableView("Can't open this file", systemImage: "exclamationmark.triangle",
                                           description: Text("The original couldn't be decoded."))
                }
                if model.loading && !model.failed { ProgressView().tint(.white) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            if model.image != nil {
                Label(comparing ? "Original" : "Hold to compare", systemImage: "square.split.2x1")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(comparing ? .black : .white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(comparing ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.black.opacity(0.6)), in: Capsule())
                    .padding(14)
                    .allowsHitTesting(false)
                    .animation(.easeInOut(duration: 0.15), value: comparing)
            }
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
            Button { withAnimation(.smooth) { model.useNewLookVersion() } } label: {
                Text("Use new version").frame(minHeight: 44).contentShape(Rectangle())
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16).padding(.top, 8)
    }

    // MARK: Tools

    private func controls(compact: Bool) -> some View {
        VStack(spacing: compact ? 12 : 16) {
            SegmentBar(selection: $tool, segments: Tool.allCases)
                .padding(.horizontal, 60)
            Group {
                if compact {
                    switch tool {
                    case .adjust:
                        CompactAdjustPanel(adjustments: $model.recipe.adjustments,
                                           sharpen: $model.recipe.sharpen, noiseReduction: $model.recipe.noiseReduction)
                    case .crop:
                        CropTools(model: model, compact: true)
                    }
                } else {
                    ScrollView {
                        switch tool {
                        case .adjust:
                            AdjustPanel(adjustments: $model.recipe.adjustments,
                                        sharpen: $model.recipe.sharpen, noiseReduction: $model.recipe.noiseReduction)
                        case .crop:
                            CropTools(model: model, compact: false)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: 250)
                }
            }
            .padding(.horizontal, compact ? 14 : 22)
            .padding(.bottom, compact ? 8 : 16)
        }
        .padding(.top, compact ? 10 : 14)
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
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.bottom, 7)
        .animation(.smooth(duration: 0.2), value: selection)
    }
}

private struct CropTools: View {
    @Bindable var model: EditorModel
    var compact = false

    var body: some View {
        VStack(spacing: compact ? 7 : 15) {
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
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if compact {
                // One row: straighten slider plus icon-only rotate and flips.
                HStack(alignment: .bottom, spacing: 8) {
                    FineSlider(title: "Straighten", value: $model.straighten, range: -15...15, format: .degrees)
                    iconTool("Rotate", "rotate.right") { model.rotate() }
                    iconTool("Flip horizontal", "arrow.left.and.right.righttriangle.left.righttriangle.right") { model.flipHorizontal() }
                    iconTool("Flip vertical", "arrow.up.and.down.righttriangle.up.righttriangle.down") { model.flipVertical() }
                }
            } else {
                FineSlider(title: "Straighten", value: $model.straighten, range: -15...15, format: .degrees)
                HStack(spacing: 12) {
                    tool("Rotate", "rotate.right") { model.rotate() }
                    tool("Flip H", "arrow.left.and.right.righttriangle.left.righttriangle.right") { model.flipHorizontal() }
                    tool("Flip V", "arrow.up.and.down.righttriangle.up.righttriangle.down") { model.flipVertical() }
                }
            }
        }
    }

    private func iconTool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.smooth) { action() } } label: {
            Image(systemName: symbol).font(.system(size: 17))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.08), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.smooth) { action() } } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.system(size: 12))
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
