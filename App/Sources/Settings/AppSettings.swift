import CaptureKit
import DevelopKit
import Foundation
import Observation

/// User settings (SPEC §10), persisted in UserDefaults. One instance, owned by `AppModel`.
@MainActor @Observable
final class AppSettings {
    enum DefaultLens: String, CaseIterable, Identifiable { case ultraWide, wide, lastUsed; var id: Self { self } }
    enum ExportQuality: String, CaseIterable, Identifiable {
        case high, medium, small
        var id: Self { self }
        var value: Double { switch self { case .high: 0.92; case .medium: 0.85; case .small: 0.75 } }
        var label: String { switch self { case .high: "High"; case .medium: "Medium"; case .small: "Small" } }
    }
    enum ExportSize: Int, CaseIterable, Identifiable {
        case full = 0, px4096 = 4096, px2048 = 2048
        var id: Self { self }
        var maxDimension: Int? { self == .full ? nil : rawValue }
        var label: String { self == .full ? "Full size" : "\(rawValue) px" }
    }

    private let defaults: UserDefaults

    // Camera
    var defaultLens: DefaultLens { didSet { save("defaultLens", defaultLens.rawValue) } }
    var mirrorFrontCamera: Bool { didSet { save("mirrorFrontCamera", mirrorFrontCamera) } }
    var muteShutter: Bool { didSet { save("muteShutter", muteShutter) } }
    var showGrid: Bool { didSet { save("showGrid", showGrid) } }
    var showLevel: Bool { didSet { save("showLevel", showLevel) } }
    var volumeButtonsCapture: Bool { didSet { save("volumeButtonsCapture", volumeButtonsCapture) } }
    var saveLocation: Bool { didSet { save("saveLocation", saveLocation) } }
    var preserveExposure: Bool { didSet { save("preserveExposure", preserveExposure) } }
    var nightChip: Bool { didSet { save("nightChip", nightChip) } }
    /// iPhone Duo: mirror the live preview on the outer display for the subject.
    var subjectPreview: Bool { didSet { save("subjectPreview", subjectPreview) } }

    // Export
    var exportFormat: ExportFormat { didSet { save("exportFormat", exportFormat.rawValue) } }
    var exportQuality: ExportQuality { didSet { save("exportQuality", exportQuality.rawValue) } }
    var exportSize: ExportSize { didSet { save("exportSize", exportSize.rawValue) } }
    var heif10Bit: Bool { didSet { save("heif10Bit", heif10Bit) } }
    var autoExport: Bool { didSet { save("autoExport", autoExport) } }
    var saveRawWithExport: Bool { didSet { save("saveRawWithExport", saveRawWithExport) } }

    // Library
    var retention: RetentionPolicy { didSet { save("retention", retention.rawValue) } }
    var backUpOriginals: Bool { didSet { save("backUpOriginals", backUpOriginals) } }

    // Privacy
    var crashReports: Bool { didSet { save(CrashReporting.enabledKey, crashReports) } }

    // State
    var onboardingDone: Bool { didSet { save("onboardingDone", onboardingDone) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        defaultLens = DefaultLens(rawValue: defaults.string(forKey: "defaultLens") ?? "") ?? .wide
        mirrorFrontCamera = bool("mirrorFrontCamera", true)
        muteShutter = bool("muteShutter", false)
        showGrid = bool("showGrid", false)
        showLevel = bool("showLevel", false)
        volumeButtonsCapture = bool("volumeButtonsCapture", true)
        saveLocation = bool("saveLocation", false)
        preserveExposure = bool("preserveExposure", false)
        nightChip = bool("nightChip", true)
        subjectPreview = bool("subjectPreview", true)
        exportFormat = ExportFormat(rawValue: defaults.string(forKey: "exportFormat") ?? "") ?? .heif
        exportQuality = ExportQuality(rawValue: defaults.string(forKey: "exportQuality") ?? "") ?? .high
        exportSize = ExportSize(rawValue: defaults.integer(forKey: "exportSize")) ?? .full
        heif10Bit = bool("heif10Bit", false)
        autoExport = bool("autoExport", false)
        saveRawWithExport = bool("saveRawWithExport", false)
        retention = RetentionPolicy(rawValue: defaults.string(forKey: "retention") ?? "") ?? .keepForever
        backUpOriginals = bool("backUpOriginals", true)
        crashReports = bool(CrashReporting.enabledKey, true)
        onboardingDone = bool("onboardingDone", false) || ProcessInfo.processInfo.arguments.contains("-skipOnboarding")
    }

    private func save(_ key: String, _ value: Any) { defaults.set(value, forKey: key) }

    var exportSettings: ExportSettings {
        ExportSettings(format: exportFormat, quality: exportQuality.value, maxDimension: exportSize.maxDimension,
                       tenBit: exportFormat == .heif && heif10Bit)
    }
}
