import CaptureKit
import DevelopCore
import DevelopKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Library grid with day sections → filmstrip viewer → editor (SPEC §8).
struct GalleryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var opened: PhotoRoute?
    @State private var columns = 3
    @State private var favoritesOnly = false
    @State private var importingFiles = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPhotosPicker = false
    @GestureState private var pinch: CGFloat = 1

    struct PhotoRoute: Hashable { let id: UUID }

    private var visible: [StoredPhoto] { favoritesOnly ? app.photos.filter(\.meta.favorite) : app.photos }

    var body: some View {
        NavigationStack {
            Group {
                if app.photos.isEmpty {
                    emptyState
                } else if visible.isEmpty {
                    ContentUnavailableView("No favourites yet", systemImage: "heart",
                                           description: Text("Tap the heart on a photo to add it here."))
                } else {
                    grid
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle(favoritesOnly ? "Favourites" : "Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(item: $opened) { route in
                PhotoPager(initialID: route.id, photos: visible)
            }
        }
        .tint(Theme.accent)
        .statusBarHidden()
        .fileImporter(isPresented: $importingFiles, allowedContentTypes: [.rawImage], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await app.importFiles(urls) } }
        }
        .photosPicker(isPresented: $showPhotosPicker, selection: $pickerItems, matching: .images, photoLibrary: .shared())
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            pickerItems = []
            Task { await importFromPhotos(items) }
        }
    }

    // MARK: Grid

    private var grid: some View {
        let sections = DaySection.group(visible)
        let gridItems = Array(repeating: GridItem(.flexible(), spacing: 2), count: columns)
        return ScrollView {
            LazyVGrid(columns: gridItems, spacing: 2, pinnedViews: [.sectionHeaders]) {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.photos) { photo in
                            Button { opened = PhotoRoute(id: photo.id) } label: { GridCell(photo: photo) }
                                .buttonStyle(.plain)
                                .contextMenu { contextMenu(photo) }
                        }
                    } header: {
                        Text(section.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(Theme.background.opacity(0.92))
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .scaleEffect(pinch, anchor: .center)
        .simultaneousGesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in state = min(max(value.magnification, 0.85), 1.15) }
                .onEnded { value in
                    withAnimation(.smooth(duration: 0.3)) {
                        if value.magnification > 1.15 { columns = max(2, columns - 1) }
                        if value.magnification < 0.85 { columns = min(6, columns + 1) }
                    }
                }
        )
    }

    @ViewBuilder private func contextMenu(_ photo: StoredPhoto) -> some View {
        Button { Task { await app.toggleFavorite(photo) } } label: {
            Label(photo.meta.favorite ? "Unfavourite" : "Favourite", systemImage: photo.meta.favorite ? "heart.slash" : "heart")
        }
        Button { Task { await app.saveToPhotos(photo) } } label: { Label("Save to Photos", systemImage: "square.and.arrow.down") }
        Button(role: .destructive) { Task { await app.delete(photo) } } label: { Label("Delete", systemImage: "trash") }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: { Image(systemName: "chevron.down") }
                .accessibilityLabel("Back to camera")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !app.photos.isEmpty {
                Button { withAnimation(.smooth) { favoritesOnly.toggle() } } label: {
                    Image(systemName: favoritesOnly ? "heart.fill" : "heart")
                }
                .accessibilityLabel(favoritesOnly ? "Show all photos" : "Show favourites")
            }
            Menu {
                importButtons
                if !app.trashed.isEmpty {
                    Divider()
                    NavigationLink { TrashView() } label: {
                        Label("Recently Deleted (\(app.trashed.count))", systemImage: "trash")
                    }
                }
            } label: { Image(systemName: "ellipsis") }
            .accessibilityLabel("More")
        }
    }

    @ViewBuilder private var importButtons: some View {
        Button { showPhotosPicker = true } label: { Label("Import RAW from Photos", systemImage: "photo.on.rectangle") }
        Button { importingFiles = true } label: { Label("Import RAW from Files", systemImage: "folder") }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "camera.aperture").font(.system(size: 40, weight: .thin)).foregroundStyle(Theme.accent)
            Text("No photos yet").font(.system(size: 20, weight: .semibold))
            Text("Photos you take with \(AppBrand.displayName) appear here, with their RAW originals.")
                .font(.system(size: 15)).foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center).frame(maxWidth: 280)
            Button("Take a photo") { dismiss() }
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(.black)
                .padding(.horizontal, 24).padding(.vertical, 12)
                .background(Theme.accent, in: Capsule())
                .padding(.top, 6)
            Menu("Import RAW") { importButtons }
                .font(.system(size: 15)).foregroundStyle(Theme.accent)
        }
        .foregroundStyle(.white)
    }

    /// Photos import: only assets with a RAW resource are accepted (SPEC §8.4).
    private func importFromPhotos(_ items: [PhotosPickerItem]) async {
        var urls: [URL] = [], skipped = 0
        for item in items {
            if let file = try? await item.loadTransferable(type: RAWFile.self) { urls.append(file.url) } else { skipped += 1 }
        }
        if !urls.isEmpty { await app.importFiles(urls) }
        if skipped > 0 {
            app.show(ToastMessage(text: skipped == items.count ? "Those photos have no RAW original" : "\(skipped) had no RAW original"))
        }
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }
}

/// A RAW resource received from the Photos picker, copied to a temp file.
struct RAWFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .rawImage) { received in
            let ext = received.file.pathExtension.isEmpty ? "dng" : received.file.pathExtension
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: url)
            return RAWFile(url: url)
        }
    }
}

struct DaySection: Identifiable {
    let id: Date
    let title: String
    let photos: [StoredPhoto]

    static func group(_ photos: [StoredPhoto], calendar: Calendar = .current, now: Date = .now) -> [DaySection] {
        let byDay = Dictionary(grouping: photos) { calendar.startOfDay(for: $0.meta.captureDate) }
        return byDay.keys.sorted(by: >).map { day in
            let title: String
            if calendar.isDateInToday(day) { title = "Today" }
            else if calendar.isDateInYesterday(day) { title = "Yesterday" }
            else if calendar.isDate(day, equalTo: now, toGranularity: .year) { title = day.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
            else { title = day.formatted(date: .long, time: .omitted) }
            return DaySection(id: day, title: title, photos: byDay[day] ?? [])
        }
    }
}

private struct GridCell: View {
    @Environment(AppModel.self) private var app
    let photo: StoredPhoto

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumb = app.thumbnails[photo.id] {
                    Image(uiImage: thumb).resizable().scaledToFill()
                } else {
                    Theme.surface.task { await app.loadThumbnail(photo) }
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    if photo.meta.favorite { Image(systemName: "heart.fill") }
                    if photo.meta.kind == .processed { Text("HEIF").font(.system(size: 9, weight: .bold)) }
                }
                .font(.system(size: 11))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 3)
                .padding(5)
            }
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
    }

    private var accessibilityText: String {
        var parts = ["Photo", photo.recipe.look.displayName, photo.meta.captureDate.formatted(date: .abbreviated, time: .shortened)]
        if photo.meta.favorite { parts.append("Favourite") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Viewer

/// Filmstrip viewer: swipe between photos, thumbnail scrubber, actions (SPEC §8.1–8.2).
struct PhotoPager: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let photos: [StoredPhoto]
    @State private var currentID: UUID?
    @State private var images: [UUID: UIImage] = [:]
    @State private var chromeHidden = false
    @State private var showInfo = false
    @State private var editing: StoredPhoto?
    @State private var shareItem: ShareItem?
    @State private var busy = false

    init(initialID: UUID, photos: [StoredPhoto]) {
        self.photos = photos
        _currentID = State(initialValue: initialID)
    }

    /// Live copy (favourite / recipe changes land in `app.photos`).
    private var current: StoredPhoto? {
        guard let currentID else { return nil }
        return app.photos.first { $0.id == currentID }
    }
    private var livePhotos: [StoredPhoto] { photos.compactMap { p in app.photos.first { $0.id == p.id } } }

    var body: some View {
        VStack(spacing: 0) {
            pager
            if !chromeHidden {
                scrubber
                actionBar
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationBarBackButtonHidden(chromeHidden)
        .toolbar(chromeHidden ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let current {
                    VStack(spacing: 1) {
                        Text(current.meta.captureDate.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 15, weight: .semibold))
                        Text(current.meta.captureDate.formatted(date: .omitted, time: .shortened)).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let current {
                    Button { showInfo = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel("Info")
                    Button { Task { await app.toggleFavorite(current) } } label: {
                        Image(systemName: current.meta.favorite ? "heart.fill" : "heart")
                    }
                    .accessibilityLabel(current.meta.favorite ? "Unfavourite" : "Favourite")
                }
            }
        }
        .sheet(isPresented: $showInfo) {
            if let current { PhotoInfoSheet(photo: current).presentationDetents([.medium, .large]) }
        }
        .fullScreenCover(item: $editing) { photo in
            EditorView(photo: photo)
                .onDisappear { images[photo.id] = nil }
                .toastHost()
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: item.urls).ignoresSafeArea()
        }
        .onChange(of: app.photos.map(\.id)) { _, ids in
            // The current photo was deleted: move to a neighbour or leave.
            if let currentID, !ids.contains(currentID) {
                if let next = livePhotos.first { self.currentID = next.id } else { dismiss() }
            }
        }
    }

    private var pager: some View {
        TabView(selection: $currentID) {
            ForEach(livePhotos) { photo in
                ZoomableImage(image: images[photo.id] ?? app.thumbnails[photo.id])
                    .tag(Optional(photo.id))
                    .task(id: photo.recipe) { await render(photo) }
                    .onTapGesture { withAnimation(.smooth(duration: 0.25)) { chromeHidden.toggle() } }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .overlay(alignment: .bottom) {
            if let current, current.recipe.hasNewerLook, !chromeHidden {
                Text("Updated \(current.recipe.look.displayName) available in Edit")
                    .font(.system(size: 12)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(8)
            }
        }
    }

    private var scrubber: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 2) {
                    ForEach(livePhotos) { photo in
                        let selected = photo.id == currentID
                        Button { withAnimation(.smooth(duration: 0.25)) { currentID = photo.id } } label: {
                            Group {
                                if let thumb = app.thumbnails[photo.id] {
                                    Image(uiImage: thumb).resizable().scaledToFill()
                                } else {
                                    Theme.surface.task { await app.loadThumbnail(photo) }
                                }
                            }
                            .frame(width: selected ? 44 : 30, height: 44)
                            .clipped()
                            .overlay { if selected { Rectangle().stroke(Theme.accent, lineWidth: 1.5) } }
                        }
                        .buttonStyle(.plain)
                        .id(photo.id)
                        .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 52)
            .onChange(of: currentID) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
            .onAppear { proxy.scrollTo(currentID, anchor: .center) }
        }
    }

    private var actionBar: some View {
        HStack {
            barButton("Edit", symbol: "slider.horizontal.3") { editing = current }
            barButton("Share", symbol: "square.and.arrow.up") { Task { await share() } }
            barButton("Save", symbol: "square.and.arrow.down") {
                guard let current else { return }
                Task { busy = true; await app.saveToPhotos(current); busy = false }
            }
            barButton("Delete", symbol: "trash") {
                guard let current else { return }
                Task { await app.delete(current) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6).padding(.bottom, 4)
        .overlay { if busy { ProgressView().tint(.white) } }
        .disabled(busy || current == nil)
    }

    private func barButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.9))
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func render(_ photo: StoredPhoto) async {
        if let image = await Renderer.render(photo, maxDimension: 2048) { images[photo.id] = image }
    }

    private func share() async {
        guard let current else { return }
        busy = true
        defer { busy = false }
        guard let url = await app.exportFile(current) else {
            app.show(ToastMessage(text: "Couldn't develop this photo")); return
        }
        shareItem = ShareItem(urls: [url])
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Pinch and double-tap zoom with panning.
struct ZoomableImage: View {
    let image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable().scaledToFit()
                        .scaleEffect(scale * pinch)
                        .offset(x: offset.width + drag.width, y: offset.height + drag.height)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                MagnifyGesture()
                    .updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { value in
                        scale = min(max(scale * value.magnification, 1), 6)
                        if scale == 1 { offset = .zero }
                    }
            )
            .simultaneousGesture(scale > 1 ? DragGesture()
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in offset.width += value.translation.width; offset.height += value.translation.height }
                : nil)
            .onTapGesture(count: 2) {
                withAnimation(.smooth(duration: 0.3)) {
                    if scale > 1 { scale = 1; offset = .zero } else { scale = 2.5 }
                }
            }
        }
    }
}

struct PhotoInfoSheet: View {
    let photo: StoredPhoto
    @State private var fileSize: Int64?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Taken", value: photo.meta.captureDate.formatted(date: .long, time: .shortened))
                    if let lens = photo.meta.lensLabel, !lens.isEmpty { LabeledContent("Lens", value: lens) }
                    if let iso = photo.meta.iso { LabeledContent("ISO", value: "\(Int(iso.rounded()))") }
                    if let t = photo.meta.exposureDuration { LabeledContent("Shutter", value: Self.shutter(t)) }
                    LabeledContent("Original", value: photo.meta.kind == .bayerRAW ? "RAW (DNG)" : "Processed (HEIF)")
                    if let fileSize { LabeledContent("File size", value: fileSize.formatted(.byteCount(style: .file))) }
                    if photo.meta.source == .imported { LabeledContent("Source", value: "Imported") }
                }
                Section("Look") {
                    LabeledContent("Look", value: "\(photo.recipe.look.displayName) v\(photo.recipe.lookVersion)")
                    LabeledContent("Edited", value: photo.recipe.adjustments.isZero && photo.recipe.crop == nil ? "No" : "Yes")
                    LabeledContent("Saved to Photos", value: photo.meta.exportedToPhotos ? "Yes" : "No")
                }
            }
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                let url = photo.originalURL
                fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    static func shutter(_ t: Double) -> String {
        t >= 0.5 ? String(format: "%.1f s", t) : "1/\(Int((1 / t).rounded())) s"
    }
}
