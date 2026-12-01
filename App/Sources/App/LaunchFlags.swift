import Foundation

/// Launch arguments, for the Simulator, UI tests, screenshots and debugging. TestFlight builds
/// can't be launched with arguments; the debug overlays are off in Release regardless.
enum LaunchFlags {
    private static func has(_ flag: String) -> Bool { ProcessInfo.processInfo.arguments.contains(flag) }
    private static func debugOnly(_ flag: String) -> Bool {
        #if DEBUG
        has(flag)
        #else
        false
        #endif
    }

    static let skipOnboarding = has("-skipOnboarding")
    /// The mock camera on a device (the Simulator always uses it).
    static let mockCamera = has("-mockCamera")
    /// The mock previews the night street first, whatever the orientation.
    static let mockDark = has("-mockDark")
    /// Shows the outer-display subject preview full screen (the Simulator never presents it).
    static let subjectPreviewDemo = has("-subjectPreviewDemo")
    /// Viewfinder pipeline counters over the viewfinder.
    static let previewDebug = debugOnly("-previewDebug")
    /// Container size, safe-area insets and reserved regions over the camera.
    static let layoutDebug = debugOnly("-layoutDebug")
}
