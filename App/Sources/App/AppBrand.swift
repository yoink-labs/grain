import Foundation

/// The user-facing product name. Its only source is `APP_DISPLAY_NAME` in
/// `Config/Brand.xcconfig`, injected into Info.plist as `AppDisplayName`.
/// Never hard-code the product name anywhere else.
enum AppBrand {
    static let displayName: String =
        Bundle.main.object(forInfoDictionaryKey: "AppDisplayName") as? String ?? "Camera"
}
