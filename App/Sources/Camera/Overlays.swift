import CoreMotion
import SwiftUI

/// Device tilt for the level overlay (SPEC §4.1). Updates at 30 Hz while visible.
@MainActor @Observable
final class LevelMonitor {
    private let motion = CMMotionManager()
    /// Roll in degrees: 0 = level in portrait.
    private(set) var roll: Double = 0
    /// True when the phone points down at a table (top-down shot).
    private(set) var facingDown = false
    private(set) var available = false

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        available = true
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let g = data?.gravity else { return }
            MainActor.assumeIsolated {
                self?.roll = atan2(g.x, -g.y) * 180 / .pi
                self?.facingDown = g.z < -0.85
            }
        }
    }

    func stop() { motion.stopDeviceMotionUpdates() }
}

/// Horizon line that turns cream within ±1°.
struct LevelOverlay: View {
    @State private var monitor = LevelMonitor()

    var body: some View {
        GeometryReader { proxy in
            let snapped = abs(monitor.roll) <= 1
            // Nearest of portrait/landscape orientations.
            let angle = monitor.roll - (monitor.roll / 90).rounded() * 90
            ZStack {
                if monitor.facingDown {
                    Circle().stroke(snapped ? Theme.accent : .white.opacity(0.7), lineWidth: 1).frame(width: 36, height: 36)
                } else {
                    HStack(spacing: 10) {
                        Rectangle().frame(width: 40, height: 1)
                        Rectangle().frame(width: 80, height: snapped ? 1.5 : 1).rotationEffect(.degrees(-angle))
                        Rectangle().frame(width: 40, height: 1)
                    }
                    .foregroundStyle(abs(angle) <= 1 ? Theme.accent : .white.opacity(0.7))
                }
            }
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            .onChange(of: abs(angle) <= 1) { _, level in
                if level { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
            }
        }
        .allowsHitTesting(false)
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
        .accessibilityHidden(true)
    }
}
