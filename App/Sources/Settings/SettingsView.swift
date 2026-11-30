import CaptureKit
import DevelopKit
import SwiftUI

/// Settings (SPEC §10): grouped list, opened from the camera's gear.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var storage: AppModel.StorageUse?

    var body: some View {
        @Bindable var settings = app.settings
        NavigationStack {
            Form {
                Section {
                    Picker("Default lens", selection: $settings.defaultLens) {
                        Text("0.5×").tag(AppSettings.DefaultLens.ultraWide)
                        Text("1×").tag(AppSettings.DefaultLens.wide)
                        Text("Last used").tag(AppSettings.DefaultLens.lastUsed)
                    }
                    Toggle("Grid", isOn: $settings.showGrid)
                    Toggle("Level", isOn: $settings.showLevel)
                    Toggle("Night suggestion", isOn: $settings.nightChip)
                    Toggle("Mirror front camera", isOn: $settings.mirrorFrontCamera)
                    Toggle("Mute shutter sound", isOn: $settings.muteShutter)
                    Toggle("Volume buttons take photos", isOn: $settings.volumeButtonsCapture)
                    Toggle("Preserve exposure", isOn: $settings.preserveExposure)
                    Toggle("Save location", isOn: $settings.saveLocation)
                } header: {
                    Text("Camera")
                } footer: {
                    Text("Night suggestion shows a moon button in low light. It never switches looks by itself.")
                }

                Section {
                    Picker("Format", selection: $settings.exportFormat) {
                        Text("HEIF").tag(ExportFormat.heif)
                        Text("JPEG").tag(ExportFormat.jpeg)
                    }
                    Picker("Quality", selection: $settings.exportQuality) {
                        ForEach(AppSettings.ExportQuality.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Size", selection: $settings.exportSize) {
                        ForEach(AppSettings.ExportSize.allCases) { Text($0.label).tag($0) }
                    }
                    if settings.exportFormat == .heif {
                        Toggle("HEIF 10-bit", isOn: $settings.heif10Bit)
                    }
                    Toggle("Save to Photos automatically", isOn: $settings.autoExport)
                    Toggle("Include RAW in Photos", isOn: $settings.saveRawWithExport)
                } header: {
                    Text("Export")
                } footer: {
                    Text("Photos are always exported in Display P3 with sharpening tuned to the export size. Your RAW originals stay in \(AppBrand.displayName) either way.")
                }

                Section {
                    Picker("Keep RAW originals", selection: $settings.retention) {
                        Text("Forever").tag(RetentionPolicy.keepForever)
                        Text("30 days, then Trash").tag(RetentionPolicy.trashAfter30Days)
                    }
                    NavigationLink {
                        TrashView()
                    } label: {
                        LabeledContent("Recently Deleted", value: app.trashed.isEmpty ? "" : "\(app.trashed.count)")
                    }
                    Toggle("Back up RAW originals", isOn: $settings.backUpOriginals)
                    if let storage {
                        LabeledContent("Library", value: storage.libraryBytes.formatted(.byteCount(style: .file)))
                        LabeledContent("Free on this iPhone", value: storage.freeBytes.formatted(.byteCount(style: .file)))
                    }
                } header: {
                    Text("Library")
                } footer: {
                    if settings.retention == .trashAfter30Days && !settings.autoExport {
                        Text("Photos you haven't saved to Photos will be deleted after 60 days (30 days, then 30 in Recently Deleted). Favourites are never removed.")
                            .foregroundStyle(Theme.accent)
                    } else {
                        Text("Recently Deleted keeps photos for 30 days. Turning off backup keeps RAW originals out of iCloud backups to save space.")
                    }
                }

                Section {
                    Toggle("Send crash reports", isOn: $settings.crashReports)
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("Crash reports contain technical details only: no photos, locations or personal information. Changes take effect the next time you open \(AppBrand.displayName).")
                }

                Section("About") {
                    LabeledContent("Version", value: AppModel.versionString)
                    NavigationLink("Privacy") { AboutText.privacy }
                    NavigationLink("Acknowledgements") { AboutText.acknowledgements }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .task { storage = await app.storageUse() }
        }
        .tint(Theme.accent)
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
    }
}

enum AboutText {
    static var privacy: some View {
        ScrollView {
            Text("""
            \(AppBrand.displayName) has no account and no ads, and never uploads your photos. Everything is developed on your iPhone.

            If "Send crash reports" is on, the app sends crash and error reports to Sentry so we can fix problems. They contain technical details (device model, iOS version, what the app was doing), never your photos, their locations or anything that identifies you. You can turn this off in Settings.

            Location is only added to photos if you turn on "Save location".
            """)
            .font(.system(size: 15))
            .foregroundStyle(.white.opacity(0.85))
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Privacy")
    }

    static var acknowledgements: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Sentry Cocoa SDK").font(.headline)
                Text("Copyright (c) 2015 Sentry. Licensed under the MIT License.")
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
                Text("Sample photos in the Simulator build come from raw.pixls.us and RawDB (CC0).")
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Acknowledgements")
    }
}
