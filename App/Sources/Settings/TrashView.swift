import CaptureKit
import SwiftUI

/// Recently Deleted (SPEC §8.3): photos stay here for 30 days, then are removed for good.
struct TrashView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmEmpty = false

    var body: some View {
        Group {
            if app.trashed.isEmpty {
                ContentUnavailableView("No recently deleted photos", systemImage: "trash",
                                       description: Text("Deleted photos stay here for \(PhotoStore.trashDays) days."))
            } else {
                List {
                    Section {
                        ForEach(app.trashed) { photo in
                            TrashRow(photo: photo)
                                .swipeActions(edge: .trailing) {
                                    Button("Delete", role: .destructive) { Task { await app.deletePermanently(photo) } }
                                }
                                .swipeActions(edge: .leading) {
                                    Button("Restore") { Task { await app.restore(photo) } }.tint(Theme.accent)
                                }
                        }
                    } footer: {
                        Text("Swipe right to restore, left to delete now. Photos are deleted for good \(PhotoStore.trashDays) days after you delete them.")
                    }
                }
            }
        }
        .navigationTitle("Recently Deleted")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !app.trashed.isEmpty {
                Button("Delete All", role: .destructive) { confirmEmpty = true }
            }
        }
        .confirmationDialog("Delete \(app.trashed.count) photos for good?", isPresented: $confirmEmpty, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) { Task { await app.emptyTrash() } }
        } message: {
            Text("This removes the RAW originals and edits. It can't be undone.")
        }
        .task { await app.refreshTrash() }
    }
}

private struct TrashRow: View {
    @Environment(AppModel.self) private var app
    let photo: StoredPhoto

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let thumb = app.thumbnails[photo.id] {
                    Image(uiImage: thumb).resizable().scaledToFill()
                } else {
                    Theme.surface.task { await app.loadThumbnail(photo, maxDimension: 160) }
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(photo.meta.captureDate.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 15))
                Text(daysLeft).font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private var daysLeft: String {
        guard let at = photo.meta.trashedAt else { return "" }
        let left = PhotoStore.trashDays - (Calendar.current.dateComponents([.day], from: at, to: .now).day ?? 0)
        return left <= 1 ? "Deleted tomorrow" : "\(left) days left"
    }
}
