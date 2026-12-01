import CaptureKit
import CoreGraphics
import DevelopCore
import SwiftUI
import Testing
@testable import CameraApp

/// Layout decisions for every device shape (SPEC §5): never letterbox a phone layout.
struct CameraLayoutTests {
    @Test func everyScreenIsFullScreen() {
        for size in [CGSize(width: 402, height: 874), CGSize(width: 874, height: 402),   // iPhone
                     CGSize(width: 466, height: 678), CGSize(width: 760, height: 820),   // Duo outer, inner
                     CGSize(width: 951, height: 669), CGSize(width: 1376, height: 1032)] { // Duo inner landscape, iPad
            #expect(CameraLayoutKind.choose(size: size, fold: nil) == .fullScreen)
        }
        // Book-style (vertical) fold: still full screen.
        #expect(CameraLayoutKind.choose(size: CGSize(width: 820, height: 760),
                                        fold: CGRect(x: 402, y: 0, width: 16, height: 760)) == .fullScreen)
    }

    /// Side columns only for a phone held sideways; the Duo's wide inner display and iPad keep
    /// the bottom bar (side columns there read as a UI turned 90°).
    @Test func onlyShortWideScreensUseSideControls() {
        #expect(CameraOverlayLayout.usesSideControls(CGSize(width: 874, height: 402)))    // iPhone landscape
        #expect(CameraOverlayLayout.usesSideControls(CGSize(width: 678, height: 466)))    // Duo outer landscape
        #expect(!CameraOverlayLayout.usesSideControls(CGSize(width: 951, height: 669)))   // Duo inner, wide
        #expect(!CameraOverlayLayout.usesSideControls(CGSize(width: 1376, height: 1032))) // iPad landscape
        #expect(!CameraOverlayLayout.usesSideControls(CGSize(width: 669, height: 951)))   // Duo inner, tall
    }

    @Test func halfFoldedWithHorizontalFoldIsTripod() {
        let size = CGSize(width: 820, height: 760)
        let fold = CGRect(x: 0, y: 372, width: 820, height: 16)
        #expect(CameraLayoutKind.choose(size: size, fold: fold) == .tripod(fold: fold))
    }

    @Test func brandNameComesFromConfig() {
        #expect(!AppBrand.displayName.isEmpty)
        #expect(AppBrand.displayName != "Camera", "AppDisplayName missing from Info.plist")
    }
}

/// What you see is what you get (SPEC §4.2): the viewfinder fills the screen, and the saved
/// photo is exactly the undimmed region of it.
struct ViewfinderGeometryTests {
    static let screens: [CGSize] = [
        CGSize(width: 466, height: 678), CGSize(width: 678, height: 466),   // Duo outer
        CGSize(width: 669, height: 951), CGSize(width: 951, height: 669),   // Duo inner
        CGSize(width: 402, height: 874), CGSize(width: 874, height: 402),   // iPhone
        CGSize(width: 1032, height: 1376),                                  // iPad
    ]

    /// The Duo screens fill edge to edge, and with the default Full shape the photo is the
    /// whole screen: nothing is dimmed, so no band sits under the controls.
    @Test func duoScreensAreFullBleedInEveryOrientation() {
        for screen in Self.screens.prefix(4) {
            let frameAspect = screen.width > screen.height ? 4.0 / 3 : 3.0 / 4
            let g = ViewfinderGeometry(screen: screen, frameAspect: frameAspect, aspect: AspectRatio.full.value)
            let bounds = CGRect(origin: .zero, size: screen)
            #expect(g.fills, "\(screen)")
            #expect(g.image.contains(bounds), "camera frame covers every point of \(screen)")
            #expect(g.photo == bounds, "nothing dimmed on \(screen)")
        }
    }

    @Test func photoIsExactlyTheVisibleCropOfTheFrame() {
        let frame = CGSize(width: 4032, height: 3024)   // sensor pixels, landscape
        for screen in Self.screens {
            for aspect in AspectRatio.allCases {
                let landscape = screen.width > screen.height
                let pixels = landscape ? frame : CGSize(width: frame.height, height: frame.width)
                let g = ViewfinderGeometry(screen: screen, frameAspect: pixels.width / pixels.height, aspect: aspect.value,
                                           band: 100...(screen.height - 200))
                // Everything that's saved is on screen: no area in the photo that wasn't in the viewfinder.
                #expect(CGRect(origin: .zero, size: screen).insetBy(dx: -0.01, dy: -0.01).contains(g.photo), "\(screen) \(aspect)")
                #expect(g.image.insetBy(dx: -0.01, dy: -0.01).contains(g.photo))
                // The crop maps to the photo rect, and the saved pixels have the chosen aspect.
                let crop = g.crop ?? CropRect(x: 0, y: 0, width: 1, height: 1)
                let saved = CGSize(width: crop.width * pixels.width, height: crop.height * pixels.height)
                let long = max(saved.width, saved.height), short = min(saved.width, saved.height)
                let visible = g.image.intersection(CGRect(origin: .zero, size: screen))
                let expected = aspect.value ?? max(visible.width, visible.height) / min(visible.width, visible.height)
                #expect(abs(long / short - expected) < 0.002, "\(screen) \(aspect): \(saved)")
                #expect(abs(g.image.minX + crop.x * g.image.width - g.photo.minX) < 0.01)
                #expect(abs(g.image.minY + crop.y * g.image.height - g.photo.minY) < 0.01)
                #expect(abs(crop.width * g.image.width - g.photo.width) < 0.01)
                #expect(abs(crop.height * g.image.height - g.photo.height) < 0.01)
                // Same orientation as the frame.
                #expect((saved.width >= saved.height) == (pixels.width >= pixels.height) || aspect == .square)
            }
        }
    }

    @Test func duoOuterCropsTheSidesItHides() {
        // 3:4 frame on the 466×678 outer display: fills, ~8% of the width is off screen, so the
        // photo is the on-screen 3:4 part of it (and dims a thin band above and below).
        let g = ViewfinderGeometry(screen: CGSize(width: 466, height: 678), frameAspect: 3.0 / 4, aspect: 4.0 / 3)
        let crop = try! #require(g.crop)
        #expect(abs(g.photo.width - 466) < 0.5 && abs(g.photo.height - 466 * 4 / 3) < 0.5)
        #expect(crop.width < 0.95 && abs(crop.x - (1 - crop.width) / 2) < 0.001, "centred, so mirroring doesn't move it")
    }

    @Test func tallPhoneKeepsTheWholeFrame() {
        // Filling a 19.5:9 phone with 4:3 would throw away 39% of the photo: the frame fits the
        // width instead, centred between the controls, and the photo is the whole frame.
        let g = ViewfinderGeometry(screen: CGSize(width: 402, height: 874), frameAspect: 3.0 / 4, aspect: 4.0 / 3,
                                   band: 100...650)
        #expect(!g.fills)
        #expect(abs(g.image.width - 402) < 0.5 && abs(g.image.height - 536) < 0.5)
        #expect(abs(g.image.midY - 375) < 0.5)
        #expect(g.crop == nil)
    }

    @Test func cropFollowsRotationBetweenPreviewAndPhoto() {
        func same(_ a: CropRect, _ b: CropRect) -> Bool {
            abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 && abs(a.width - b.width) < 1e-9 && abs(a.height - b.height) < 1e-9
        }
        let c = CropRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        #expect(same(c.rotated(quarterTurns: 4), c))
        #expect(same(c.rotated(quarterTurns: 1), CropRect(x: 0.4, y: 0.1, width: 0.4, height: 0.3)))
        #expect(same(c.rotated(quarterTurns: 1).rotated(quarterTurns: 3), c))
    }
}

/// The photo's recipe carries the viewfinder's crop.
@MainActor
struct CaptureFramingTests {
    @Test func capturedRecipeIsCroppedToTheViewfinder() async throws {
        let defaults = UserDefaults(suiteName: "CaptureFramingTests")!
        defaults.removePersistentDomain(forName: "CaptureFramingTests")
        let camera = CameraModel(source: MockCaptureSource(fixtures: []), settings: AppSettings(defaults: defaults))
        let g = ViewfinderGeometry(screen: CGSize(width: 466, height: 678), frameAspect: 3.0 / 4, aspect: 4.0 / 3)
        camera.viewfinderCrop = g.crop
        var saved: EditRecipe?
        camera.onCapture = { _, recipe, _ in saved = recipe }
        camera.shutterPressed()
        for _ in 0..<100 where saved == nil { try await Task.sleep(for: .milliseconds(50)) }
        let recipe = try #require(saved)
        #expect(recipe.crop == g.crop)
        #expect(recipe.shotCrop == g.crop)
    }
}

/// The camera runs exactly when the screen wants it, whatever order start and stop arrive in.
@MainActor
struct CameraLifecycleTests {
    /// Opening the gallery while the camera is still starting must not leave the session
    /// running with nobody drawing its frames (a black viewfinder until relaunch).
    @Test func stopDuringAStartLeavesTheCameraStoppedAndItRestarts() async throws {
        let defaults = UserDefaults(suiteName: "CameraLifecycleTests")!
        defaults.removePersistentDomain(forName: "CameraLifecycleTests")
        let source = MockCaptureSource(fixtures: [])
        let camera = CameraModel(source: source, settings: AppSettings(defaults: defaults))
        let starting = Task { await camera.start() }
        await Task.yield()                  // the start is now waiting on the camera
        await camera.stop()
        await starting.value
        #expect(!camera.isRunning)
        #expect(await !source.diagnostics().sessionRunning)

        await camera.start()
        #expect(camera.isRunning)
        #expect(await source.diagnostics().sessionRunning)
    }
}
