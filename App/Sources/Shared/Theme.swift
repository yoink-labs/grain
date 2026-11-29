import SwiftUI

/// Visual constants (SPEC §16): black chrome, white text, one cream accent.
enum Theme {
    static let background = Color.black
    static let chrome = Color(white: 0.04)
    /// Cream accent #F1E4C8 (Display P3).
    static let accent = Color(.displayP3, red: 0.945, green: 0.894, blue: 0.784)
}
