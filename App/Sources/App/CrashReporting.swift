import Foundation
import Sentry
import Synchronization

/// Sentry crash and error reporting (SPEC §12, ARCHITECTURE §7), kept inside the free tier.
///
/// Runs only in Release builds on a real device (TestFlight), never in Debug or the
/// Simulator, and only when the build carries a DSN and the user hasn't turned reports off.
/// Errors and crashes only: no tracing, profiling, replay, hang reports, attachments,
/// screenshots, view hierarchy or PII.
///
/// The DSN comes from the `SENTRY_DSN` build setting (→ `SentryDSN` in Info.plist). It is
/// never committed: CI passes it on the `xcodebuild archive` command line, and local Release
/// builds read it from the gitignored `Config/Local.local.xcconfig`.
enum CrashReporting {
    static let enabledKey = "crashReportsEnabled"
    /// All Release builds currently ship through TestFlight.
    static let environment = "testflight"

    static var dsn: String? {
        let value = (Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String)?
            .trimmingCharacters(in: .whitespaces)
        guard let value, value.hasPrefix("https://") else { return nil }
        return value
    }

    static var userEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Release build on a physical device.
    static var buildAllowsReporting: Bool {
        #if DEBUG || targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    /// `bundleID@version+build`, matching Sentry's release naming.
    static var release: String {
        let info = Bundle.main.infoDictionary
        let id = Bundle.main.bundleIdentifier ?? "app"
        return "\(id)@\(info?["CFBundleShortVersionString"] as? String ?? "0")+\(info?["CFBundleVersion"] as? String ?? "0")"
    }

    static func start() {
        guard buildAllowsReporting, userEnabled, let dsn else { return }
        SentrySDK.start { options in
            options.dsn = dsn
            options.environment = environment
            options.releaseName = release
            options.sendDefaultPii = false
            options.maxBreadcrumbs = 20
            // Errors and crashes only.
            options.tracesSampleRate = 0
            options.configureProfiling = nil
            options.sessionReplay.sessionSampleRate = 0
            options.sessionReplay.onErrorSampleRate = 0
            options.enableAppHangTracking = false
            options.enableAutoSessionTracking = false
            options.enableAutoPerformanceTracing = false
            options.enableUIViewControllerTracing = false
            options.enableUserInteractionTracing = false
            options.enableNetworkTracking = false
            options.enableFileIOTracing = false
            options.enableCoreDataTracing = false
            options.enableNetworkBreadcrumbs = false
            options.enableCaptureFailedRequests = false
            options.enableMetricKit = false
            options.enableLogs = false
            options.attachScreenshot = false
            options.attachViewHierarchy = false
        }
    }

    /// Our own breadcrumbs: app events only, never file names, paths or locations.
    static func breadcrumb(_ category: String, _ message: String) {
        guard SentrySDK.isEnabled else { return }
        let crumb = Breadcrumb(level: .info, category: category)
        crumb.message = message
        SentrySDK.addBreadcrumb(crumb)
    }

    private static let reported = Mutex<Set<String>>([])

    /// A problem that isn't a crash but should be seen from the field (e.g. the viewfinder
    /// stalled). Always a breadcrumb; the first per category per launch is also sent as a
    /// warning event, which keeps it well inside the free tier.
    static func report(_ category: String, _ message: String) {
        breadcrumb(category, message)
        guard SentrySDK.isEnabled, reported.withLock({ $0.insert(category).inserted }) else { return }
        SentrySDK.capture(message: "\(category): \(message)") { $0.setLevel(.warning) }
    }
}
