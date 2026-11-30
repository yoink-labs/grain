import CaptureKit
import CoreGraphics
import Foundation
import Testing

/// Night suggestion metering (SPEC §4.1, §7.3).
@Suite("Scene light")
struct SceneLightTests {
    @Test("EV100 matches the usual exposure tables")
    func ev100() {
        // Sunny 16: f/16, 1/100 s, ISO 100.
        #expect(abs(SceneLight.ev100(iso: 100, exposureDuration: 1.0 / 100, aperture: 16) - 14.6) < 0.1)
        // Phone in daylight: f/1.6, 1/4000 s, ISO 50 ≈ 14.3.
        #expect(abs(SceneLight.ev100(iso: 50, exposureDuration: 1.0 / 4000, aperture: 1.6) - 14.32) < 0.05)
        // Phone preview on a lit street at night: f/1.6, 1/30 s, ISO 800 ≈ 3.
        #expect(abs(SceneLight.ev100(iso: 800, exposureDuration: 1.0 / 30, aperture: 1.6) - 3.26) < 0.1)
        #expect(SceneLight.ev100(iso: 0, exposureDuration: 1, aperture: 1.8) == .infinity)
    }

    @Test("Low light needs a dark reading to start and a brighter one to stop")
    func hysteresis() {
        let between = (SceneLight.lowLightEV + SceneLight.brightEV) / 2
        #expect(!SceneLight.isLowLight(ev: between, wasLowLight: false))
        #expect(SceneLight.isLowLight(ev: SceneLight.lowLightEV, wasLowLight: false))
        #expect(SceneLight.isLowLight(ev: between, wasLowLight: true))
        #expect(!SceneLight.isLowLight(ev: SceneLight.brightEV, wasLowLight: true))
        #expect(!SceneLight.isLowLight(ev: 15, wasLowLight: true))
    }

    @Test("Frames compute EV from their exposure, assuming a typical aperture when unknown")
    func frameEV() {
        let frame = PreviewFrame(image: .empty(), timestamp: 0, exposureDuration: 1.0 / 30, iso: 800)
        let expected = SceneLight.ev100(iso: 800, exposureDuration: 1.0 / 30, aperture: SceneLight.typicalAperture)
        #expect(frame.sceneEV100 == expected)
        #expect(PreviewFrame(image: .empty(), timestamp: 0).sceneEV100 == nil)
    }
}

@Suite("Camera geometry")
struct CameraGeometryTests {
    @Test("Preview taps map to sensor points for each rotation")
    func devicePoint() {
        let p = CGPoint(x: 0.25, y: 0.1)
        #expect(CameraGeometry.devicePoint(fromPreview: p, rotationAngle: 0, mirrored: false) == p)
        // Portrait (90°): the preview's top-left is the sensor's top-right.
        #expect(CameraGeometry.devicePoint(fromPreview: CGPoint(x: 0, y: 0), rotationAngle: 90, mirrored: false) == CGPoint(x: 0, y: 1))
        #expect(CameraGeometry.devicePoint(fromPreview: p, rotationAngle: 90, mirrored: false) == CGPoint(x: 0.1, y: 0.75))
        #expect(CameraGeometry.devicePoint(fromPreview: p, rotationAngle: 180, mirrored: false) == CGPoint(x: 0.75, y: 0.9))
        #expect(CameraGeometry.devicePoint(fromPreview: p, rotationAngle: 270, mirrored: false) == CGPoint(x: 0.9, y: 0.25))
        // Mirrored front preview flips x before rotating.
        #expect(CameraGeometry.devicePoint(fromPreview: p, rotationAngle: 90, mirrored: true) == CGPoint(x: 0.1, y: 0.25))
    }
}

@Suite("Mock metering", .enabled(if: Fixtures.available, "run scripts/fetch-fixtures.sh"))
struct MockMeteringTests {
    @Test("The mock meters each fixture from its EXIF: daylight reads bright, night reads dark")
    func fixtureEV() throws {
        let lake = try #require(Fixtures.url("apple-iphone12pro-proraw-lake-sky.dng"))
        let night = try #require(Fixtures.url("canon-eos70d-adobedng-night-street-portrait.dng"))
        // Lake: ISO 32, 1/5556 s, f/1.6 ≈ EV 15.4. Night street: ISO 3200, 1/80 s, f/4.5 ≈ EV 5.7.
        let lakeEV = try #require(MockCaptureSource(fixtures: [lake]).previewSceneEV100)
        let nightEV = try #require(MockCaptureSource(fixtures: [night]).previewSceneEV100)
        #expect(abs(lakeEV - 15.4) < 0.2)
        #expect(abs(nightEV - 5.7) < 0.2)
        #expect(!SceneLight.isLowLight(ev: lakeEV, wasLowLight: true))
    }

    @Test("Preview frames carry the fixture's exposure")
    func framesCarryExposure() async throws {
        let night = try #require(Fixtures.url("canon-eos70d-adobedng-night-street-portrait.dng"))
        let source = MockCaptureSource(fixtures: [night], frameRate: 60)
        try await source.start()
        var iterator = source.previewFrames().makeAsyncIterator()
        let frame = try #require(await iterator.next())
        await source.stop()
        #expect(frame.iso == 3200)
        #expect(frame.aperture == 4.5)
        #expect(abs((frame.sceneEV100 ?? 0) - 5.7) < 0.2)
    }
}
