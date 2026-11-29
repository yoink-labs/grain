import CoreGraphics
import Testing
@testable import CameraApp

/// Layout decisions for every device shape (SPEC §5): never letterbox a phone layout.
struct CameraLayoutTests {
    @Test func phoneIsCompact() {
        #expect(CameraLayoutKind.choose(size: CGSize(width: 402, height: 874), fold: nil) == .compact)
        #expect(CameraLayoutKind.choose(size: CGSize(width: 874, height: 402), fold: nil) == .compact)
    }

    @Test func duoOpenAndIPadAreWide() {
        #expect(CameraLayoutKind.choose(size: CGSize(width: 760, height: 820), fold: nil) == .wide)
        #expect(CameraLayoutKind.choose(size: CGSize(width: 1032, height: 1376), fold: nil) == .wide)
        #expect(CameraLayoutKind.choose(size: CGSize(width: 1376, height: 1032), fold: nil) == .wide)
    }

    @Test func halfFoldedWithHorizontalFoldIsTripod() {
        let size = CGSize(width: 820, height: 760)
        let fold = CGRect(x: 0, y: 372, width: 820, height: 16)
        #expect(CameraLayoutKind.choose(size: size, fold: fold) == .tripod(fold: fold))
    }

    @Test func verticalFoldStaysWide() {
        // Book-style fold (vertical): keep the wide layout; controls avoid the fold.
        let size = CGSize(width: 820, height: 760)
        #expect(CameraLayoutKind.choose(size: size, fold: CGRect(x: 402, y: 0, width: 16, height: 760)) == .wide)
    }

    @Test func brandNameComesFromConfig() {
        #expect(!AppBrand.displayName.isEmpty)
        #expect(AppBrand.displayName != "Camera", "AppDisplayName missing from Info.plist")
    }
}

struct CompactFrameTests {
    @Test func duoOuterDisplayIsFullBleed() {
        // 466×678 pt outer display, corner camera occlusion: no side bars, overlays on.
        let f = CompactFrame(screen: CGSize(width: 466, height: 678), safeTop: 0, safeBottom: 34,
                             aspect: 4.0 / 3, topBar: 48, controls: 196)
        #expect(abs(f.viewfinder.width - 466) < 0.5)
        #expect(f.overlaysTop && f.overlaysBottom)
    }

    @Test func tallPhoneKeepsViewfinderFullWidth() {
        let f = CompactFrame(screen: CGSize(width: 402, height: 874), safeTop: 62, safeBottom: 34,
                             aspect: 4.0 / 3, topBar: 48, controls: 196)
        #expect(abs(f.viewfinder.width - 402) < 0.5)
        #expect(f.viewfinder.minY >= 62 + 48)
    }

    @Test func squareAspectStacksWithoutOverlay() {
        let f = CompactFrame(screen: CGSize(width: 402, height: 874), safeTop: 62, safeBottom: 34,
                             aspect: 1, topBar: 48, controls: 196)
        #expect(!f.overlaysTop && !f.overlaysBottom)
    }
}
