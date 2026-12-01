import SwiftUI

/// Visual constants (SPEC §16): black chrome, white text, one cream accent.
enum Theme {
    static let background = Color.black
    static let chrome = Color(white: 0.04)
    /// Raised surfaces: sheets, panels, cards.
    static let surface = Color(white: 0.09)
    static let hairline = Color.white.opacity(0.12)
    /// Cream accent #F1E4C8 (Display P3).
    static let accent = Color(.displayP3, red: 0.945, green: 0.894, blue: 0.784)
    static let secondaryText = Color.white.opacity(0.6)
    static let tertiaryText = Color.white.opacity(0.38)

    /// Small tracked label ("TONE", "AE/AF LOCK").
    static func label(_ size: CGFloat = 11) -> Font { .system(size: size, weight: .semibold) }
    static func mono(_ size: CGFloat = 13) -> Font { .system(size: size, weight: .medium).monospacedDigit() }
}

extension View {
    /// At least 44 × 44 pt of tappable area, the whole rectangle (not just the drawn glyph).
    func tapTarget() -> some View {
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    /// Tracked small-caps style label.
    func trackedLabel(_ size: CGFloat = 11, color: Color = Theme.secondaryText) -> some View {
        font(Theme.label(size)).tracking(1.4).textCase(.uppercase).foregroundStyle(color)
    }
}

/// Round icon button used across the chrome.
struct CircleIconButton: View {
    let symbol: String
    var size: CGFloat = 44
    var active = false
    var label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .regular))
                .foregroundStyle(active ? Theme.accent : .white.opacity(0.9))
                .frame(width: size, height: size)
                .background(.white.opacity(active ? 0.14 : 0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Brief toast at the bottom of the screen (undo delete, saved to Photos, errors).
struct Toast: View {
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 16) {
            Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
    }
}
