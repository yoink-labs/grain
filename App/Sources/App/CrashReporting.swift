import Foundation
import Sentry

/// Sentry crash and error reporting (SPEC §12, ARCHITECTURE §7).
///
/// Errors, crashes and hangs only: no tracing, profiling, replay, screenshots or PII.
/// Does nothing when the build has no DSN (`SENTRY_DSN` build setting → `SentryDSN`
/// Info.plist key) or when the user turned crash reports off in Settings.
enum CrashReporting {
    static let enabledKey = "crashReportsEnabled"

    static var dsn: String? {
        let value = (Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String)?
            .trimmingCharacters(in: .whitespaces)
        guard let value, value.hasPrefix("https://") else { return nil }
        return value
    }

    static var userEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func start() {
        guard userEnabled, let dsn else { return }
        SentrySDK.start { options in
            options.dsn = dsn
            #if DEBUG
            options.environment = "debug"
            #else
            options.environment = "release"
            #endif
            options.sendDefaultPii = false
            options.tracesSampleRate = 0
            options.enableAutoSessionTracking = false
            options.attachScreenshot = false
            options.attachViewHierarchy = false
            options.enableAppHangTracking = true
        }
    }

    /// Our own breadcrumbs: app events only, never file names, paths or locations.
    static func breadcrumb(_ category: String, _ message: String) {
        guard SentrySDK.isEnabled else { return }
        let crumb = Breadcrumb(level: .info, category: category)
        crumb.message = message
        SentrySDK.addBreadcrumb(crumb)
    }
}
