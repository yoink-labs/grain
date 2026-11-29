import CaptureKit
import DevelopCore
import DevelopKit
import SwiftUI

/// Library grid → photo viewer. M5 grows this into the full editor (SPEC §8).
struct GalleryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selected: StoredPhoto?

    var body: some View {
        NavigationStack {
            Group {
                if app.photos.isEmpty {
                    ContentUnavailableView {
                        Label("No photos yet", systemImage: "camera")
                    } description: {
                        Text("Photos you take with \(AppBrand.displayName) appear here.")
                    } actions: {
                        Button("Take a photo") { dismiss() }
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 2)], spacing: 2) {
                            ForEach(app.photos) { photo in
                                Button { selected = photo } label: {
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            if let thumb = app.thumbnails[photo.id] {
                                                Image(uiImage: thumb).resizable().scaledToFill()
                                            } else {
                                                Color.white.opacity(0.05)
                                                    .task { await app.loadThumbnail(photo) }
                                            }
                                        }
                                        .clipped()
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Photo, \(photo.recipe.look.displayName)")
                            }
                        }
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }
                        .accessibilityLabel("Back to camera")
                }
            }
            .navigationDestination(item: $selected) { photo in
                PhotoViewer(photo: photo)
            }
        }
        .tint(Theme.accent)
    }
}

struct PhotoViewer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let photo: StoredPhoto
    @State private var image: UIImage?
    @State private var look: LookID
    @State private var exportURL: URL?

    init(photo: StoredPhoto) {
        self.photo = photo
        _look = State(initialValue: photo.recipe.look)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 28) {
                ForEach(LookID.userFacing, id: \.self) { l in
                    Button(l.displayName) { look = l }
                        .font(.system(size: 15, weight: l == look ? .semibold : .regular))
                        .foregroundStyle(l == look ? Theme.accent : .white.opacity(0.6))
                }
            }
            .padding(.vertical, 18)
        }
        .background(Theme.background)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                if let exportURL {
                    ShareLink(item: exportURL) { Image(systemName: "square.and.arrow.up") }
                }
                Spacer()
                Button(role: .destructive) {
                    Task { await app.delete(photo); dismiss() }
                } label: { Image(systemName: "trash") }
                .accessibilityLabel("Delete")
            }
        }
        .task(id: look) { await render() }
    }

    private func render() async {
        var current = app.photos.first { $0.id == photo.id } ?? photo
        if current.recipe.look != look {
            var recipe = current.recipe
            recipe.look = look
            recipe.lookVersion = LookRegistry.latest(look).version
            await app.updateRecipe(current, recipe)
            current.recipe = recipe
        }
        image = await Renderer.render(current, maxDimension: 2048)
        exportURL = await Self.export(current)
    }

    /// Renders a shareable HEIF into a temp file.
    static func export(_ photo: StoredPhoto) async -> URL? {
        await Task.detached(priority: .utility) {
            let source: DevelopSource = photo.meta.kind == .bayerRAW ? .rawFile(photo.originalURL) : .processed(photo.originalURL)
            guard let data = try? Developer.shared.export(source, recipe: photo.recipe, settings: ExportSettings()) else { return nil }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(photo.id.uuidString.prefix(8)).heic")
            try? data.write(to: url, options: .atomic)
            return url
        }.value
    }
}
