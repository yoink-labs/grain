# Grain: architecture

How the app in [SPEC.md](SPEC.md) is built. Milestones are in [PLAN.md](PLAN.md).

## 1. Repository layout

```
Config/                    xcconfigs: Brand (display name), Base (bundle id, team, versions)
App/                       iOS app target "CameraApp" (SwiftUI)
  Sources/
    AppBrand.swift         the only place code reads the user-facing name
    Camera/                CameraModel (@MainActor @Observable), camera screen, layouts
    Duo/                   pose detection, arrangement layouts, subject-preview accessory
    Gallery/  Editor/  Settings/  Onboarding/
    App/CrashReporting.swift  Sentry start-up (Release on device only; off when no DSN)
  Resources/               asset catalog, String Catalog, privacy manifest
Extensions/                (M7) LockedCapture, Controls (ControlWidget + intents)
Packages/DevelopKit/       Swift package shared by app, extensions, CLI and tests
  Sources/DevelopCore/     pure Swift colour science, looks, recipes, cube baking (no Core Image)
  Sources/DevelopKit/      Core Image pipeline: RAW decode, develop, preview transform, encode, stats
  Sources/CaptureKit/      CaptureSource protocol, AVFoundation source, mock source, photo library store
  Sources/look-render/     macOS CLI harness
  Tests/                   DevelopCoreTests (numeric look checks), DevelopKitTests (fixture renders)
Fixtures/                  RAW test files (fetched by script, gitignored) + README with licences
scripts/                   fetch-fixtures.sh, render-looks.sh, bootstrap.sh
docs/look-tests/           rendered contact sheets for review (small JPEGs, committed)
project.yml                XcodeGen spec (source of truth; the .xcodeproj is generated, not committed)
```

Naming: targets, modules and the bundle id are neutral (`CameraApp`, `dev.yoinklabs.filmcam`, `DevelopKit`) so the product can be renamed by changing `APP_DISPLAY_NAME` in `Config/Brand.xcconfig`. Info.plist strings (`CFBundleDisplayName`, `CFBundleName`, permission prompts) reference `$(APP_DISPLAY_NAME)`. Swift reads it via `AppBrand.displayName` (from the bundle, with a fallback).

## 2. Module graph

```
             ┌─────────────┐
             │ DevelopCore │  colour math, looks, recipes, cube bake   (Foundation + simd only)
             └──────┬──────┘
                    │
             ┌──────▼──────┐
             │ DevelopKit  │  CIRAWFilter, CI graph, encode, stats      (CoreImage, ImageIO)
             └──┬───────┬──┘
                │       │
      ┌─────────▼──┐  ┌─▼────────────┐
      │ CaptureKit │  │ look-render  │  macOS CLI (harness, contact sheets, checks)
      └─────┬──────┘  └──────────────┘
            │
   ┌────────▼─────────┐  ┌─────────────────────────┐
   │ CameraApp (iOS)  │  │ Extensions (iOS, M7)    │
   └──────────────────┘  └─────────────────────────┘
```

`DevelopCore` and `DevelopKit` build for iOS 18 and macOS 15, so the exact code that develops photos on the phone also runs in `swift test` and the CLI on a Mac. That's what lets us iterate on looks quickly and keep them under regression tests.

## 3. Capture

### 3.1 CaptureSource abstraction

```swift
public protocol CaptureSource: AnyObject, Sendable {
    var capabilities: CaptureCapabilities { get async }          // lenses, RAW support per lens, flash, EV range
    func start() async throws
    func stop() async
    func configure(_ config: CaptureConfiguration) async throws   // lens, flash, aspect, look-aware AE bias
    func focusAndExpose(at point: CGPoint, lock: Bool) async
    func setExposureBias(_ ev: Float) async
    var previewFrames: AsyncStream<PreviewFrame> { get }          // display-referred frames + metadata
    func capture(_ request: CaptureRequest) async throws -> CapturedPhoto  // DNG/HEIF data + metadata
    func setViewfinderLayer(_ layer: ViewfinderLayer) async      // real camera: rotates preview for that layer's screen
    func setInterfaceOrientation(_ o: ViewfinderOrientation) async // mock: picks a matching fixture
}
```

- `AVCaptureSource` (device): wraps the camera actor below.
- `MockCaptureSource` (Simulator, previews, UI tests): preview frames come from fixture images (developed with the neutral look into display-referred BGRA, with a slow simulated pan); `capture` returns a fixture DNG (round-robin) or, when no fixtures are bundled, a procedurally generated scene-linear test chart. Debug builds copy up to three fetched fixtures into the app bundle when present.
- The app picks the source at launch: the simulator, or `-mockCamera` launch argument, uses the mock.

### 3.2 Camera actor

```swift
actor CameraController {
    private let queue = DispatchSerialQueue(label: "camera.session")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    // AVCaptureSession, inputs, AVCapturePhotoOutput, AVCaptureVideoDataOutput
}
```

- All `AVCaptureSession` mutation happens on the actor's own serial queue (custom executor), never on the main thread. This avoids the class of crashes seen in competitor apps (session mutated from multiple threads, configuration during running changes).
- Video frames arrive on a separate `videoQueue` and go straight to the preview renderer (no actor hop per frame).
- Photo capture uses a per-request delegate object that resumes a `CheckedContinuation` exactly once (guarded), including on error and on cancellation.
- Interruption/runtime-error notifications are observed and turned into `CameraState` changes published to the `@MainActor @Observable CameraModel` the UI binds to.
- Lens switching = swapping physical device inputs inside `beginConfiguration/commitConfiguration` (RAW is per physical device; virtual multi-cam devices are not used for RAW).
- RAW format: first Bayer type from `availableRawPhotoPixelFormatTypes` filtered with `AVCapturePhotoOutput.isBayerRAWPixelFormat`. If empty for the active lens → processed fallback (HEVC, `.speed`).
- Rotation: `AVCaptureDeviceRotationCoordinator` per active device, built with the viewfinder's layer (reported from `didMoveToWindow`, so it's rebuilt on fold/unfold). Capture uses the horizon-level capture angle; preview uses the horizon-level *preview* angle for that layer, which accounts for the screen it's on (the Duo's inner display runs a quarter turn from the phone).
- Duo (iOS 27.1): `AVCaptureDeviceDirectionCoordinator` per display view (main thread), mapping to Sendable `AVCaptureDeviceDescriptor`s passed into the actor to choose a device and mirroring.
- Camera Control: `AVCaptureIndexPicker` (look) + `AVCaptureSlider` (EV) + `AVCaptureSystemZoomSlider` added via `session.addControl` where `supportsControls`. Hardware shutter via `AVCaptureEventInteraction` on the camera view.

### 3.3 Capture → disk → develop

```
shutter ─► CaptureSource.capture ─► CapturedPhoto(dng Data, metadata)
        ─► PhotoStore.ingest (atomic write of original + meta.json + recipe.json)   ← photo is safe here
        ─► quick develop (CIRAWFilter draft mode + scaleFactor, ~1/8 res) ─► thumbnail
        ─► background: screen-size develop ─► cache; optional auto-export (full develop ─► Photos)
```

Development never blocks the shutter. Full-size renders run on a `RenderQueue` actor, one at a time (memory safety), with `UIApplication.beginBackgroundTask` around exports.

## 4. Development pipeline (DevelopKit)

### 4.1 Overview

```
DNG ─► CIRAWFilter (scene-linear, our settings) ─► [halation, linear] ─► exposure
    ─► shaper (linear → [0,1] log encoding)  ─► look cube (CIColorCube, 33³ preview / 65³ export)
    ─► crop/orientation ─► resize (Lanczos) ─► output sharpening ─► grain ─► encode (HEIF/JPEG, Display P3)
```

- **Working space**: `CIContext` working colour space = extended **linear Display P3**, half-float working format; output Display P3 (sRGB transfer).
- **Decode** (`RAWDecoder`): `CIRAWFilter` with the newest decoder in `supportedDecoderVersions` (RAW 9 on iOS/macOS 27), falling back to older versions when a decoder yields no image (RAW 9's on-demand models are missing in the Simulator). `boostAmount = 0`, `boostShadowAmount = 0`, `localToneMapAmount = 0` (we own tone), `contrastAmount = 0`, `sharpnessAmount` small (we own sharpening), `luminanceNoiseReductionAmount` per look × ISO curve, `highlightRecoveryEnabled = true` where supported, lens correction on, `baselineExposure` left at the file's value (the camera's metering intent), `scaleFactor` for previews/thumbnails, `isDraftModeEnabled` for instant review.
- **Halation** (in linear, before the cube): threshold bright pixels (`CIColorMatrix` with negative bias → `CIColorClamp`), blur (`CIGaussianBlur`, radius relative to image size), tint warm red-orange, add (`CIAdditionCompositing`).
- **Look cube**: the look is a pure function `f(sceneLinearRGB) → displayLinearRGB` implemented in `DevelopCore`. It is baked into a float cube in the shaper's domain. A log shaper `s(x) = log2(1 + x/t) / log2(1 + xMax/t)` (t = 0.01, xMax = 16 i.e. +6.5 stops over mid-gray) maps unbounded scene-linear into [0, 1] with ≈ 6 cube cells per stop (65³) from mid-shadow up; the cube input is `s(x)`, the cube output is display-linear P3. (A cube-root shaper gave only ≈ 2 cells per stop around skin and shadow levels, and interpolation leaked grey's grading into skin in shade.) Implemented with built-in filters only (`CIColorMatrix` + `CIGammaAdjust` for an exact cube root, then a 4096-sample `CIColorCurves` from cube root to `s(x)`, `CIColorCube` for the look; a DevelopKit test pins Core Image to the engine on lattice points), so the pipeline runs headless on macOS with no custom kernels to compile.
- **Resize**: `CILanczosScaleTransform` to export size.
- **Output sharpening**: `CIUnsharpMask` after resize, radius in output pixels (≈ 0.8 px at 12 MP, scaled for size), strength per look × user setting. Grain is added after sharpening so it isn't sharpened.
- **Grain**: zero-mean monochrome noise from `CIRandomGenerator` (translated by a per-photo seed, so the pattern is stable per photo), blurred to the grain size (defined relative to the output short edge, so grain looks the same at any export size; amplitude normalised for the blur), modulated by a luminance mask (strongest in mid-tones, falling off in deep shadows and highlights). Amount = look base + per-stop amount × stops above ISO 100 (`Texture.grain(iso:)`), so clean daylight files get almost none. Below the 12 MP reference size (screen previews, thumbnails) the amplitude is reduced to what a downscaled full-size photo would show, so small renders don't exaggerate grain; applied multiplicatively in linear (`img × (1 + a·m·n)`), which reads as even, film-like grain across tones.
- **Decoder version**: use the file's default `decoderVersion` (the one Apple validated for that camera); newer versions are only a fallback when the default yields no image. Forcing the newest decoder ("9.dng") on older files silently decoded with a strong green cast, which went unnoticed because looks were only compared with our own neutral develop. `look-render check` now compares our neutral develop's greys against Apple's own decode of every fixture.
- **Local contrast** (`Detail.clarity`): large-radius unsharp mask (1.5% of the short edge) in display-encoded space, the job Apple's local tone mapping does in the stock camera. Applied in both develop and preview so the viewfinder matches.
- **Density** (`ColorGrade.density`): OKLab lightness drops in proportion to chroma (skin exempt), so saturated colours read deep like film dye instead of neon.
- **Skin protection**: flat-topped hue window over OKLCh 42°–86° (deep to pale skin), gated on saturation C/L 0.02–0.18, so dark skin is protected as much as light skin and saturated oranges stay gradeable.
- **Compositing rule** (learned the hard way, guarded by tests): overlays (grain, halation) are added with `CIAdditionCompositing` + `settingAlphaOne(in:)`. Blend modes such as linear dodge clamp at 1.0 (crushing scene-linear highlights), zero-alpha overlays get premultiplied away by `CIColorMatrix`, and `CIRandomGenerator` has random alpha that must be made opaque before any colour matrix.
- **Encode**: `CIContext.heifRepresentation` / `jpegRepresentation` (10-bit HEIF optional) with EXIF from the source plus our software tag.

If profiling on device shows the built-in-filter graph is too slow for 30 fps preview, the shaper + cube + grain move to a single Metal CIKernel compiled as a metallib in the app target. The look math stays in `DevelopCore`; only the evaluator changes.

### 4.2 Look model (DevelopCore)

```swift
public struct LookParameters: Codable, Hashable, Sendable {
    var whiteBalance: WhiteBalanceShift      // warmth (mired shift), tint
    var tone: ToneCurve                      // mid-gray out, slope, black, white, toe/shoulder sharpness, hue preservation
    var color: ColorGrade                    // global sat, skin protection, split tone (shadow/highlight hue+amount, balance),
                                             // hue-selective moves (reds, oranges, yellows, greens, blues)
    var texture: Texture                     // grain amount/size, halation amount/threshold
    var detail: Detail                       // sharpen amount, NR strength curve
    var meteringBias: Float                  // look-aware AE bias
}
public struct LookDefinition { let id: LookID; let version: Int; let parameters: LookParameters }
public enum LookRegistry { static func latest(_ id: LookID) -> LookDefinition; static func resolve(_ id: LookID, version: Int) -> LookDefinition }
```

- **Tone curve**: in log2 space around mid-gray, `x = log2(L / 0.18)`. A straight line (slope above mid, `shadowSlope` below) out to `shoulderStart` / `toeStart` stops, then `yk ± span · s((x − k) · slope / span)` with a soft-clip `s(t) = t / (1 + |t|^p)^(1/p)`, separate `p` (sharpness) and span for the toe (towards `black`) and the shoulder (towards `white`). Continuous slope at mid-gray, independent toe/shoulder control, never clips hard. Applied as a blend of per-channel (natural film-like highlight desaturation) and luminance-ratio (hue preserving) tone mapping: ratio dominates below mid-gray (keeps skin and shadow saturation), fading to the look's `huePreservation` by about +2.5 EV; the black lift is added as a neutral offset.
- **Colour**: done in OKLab/OKLCh (perceptually uniform hue, so hue-selective moves and skin protection behave predictably). Split tone adds a luminance-weighted a/b offset toward the shadow and highlight tint directions. Hue-selective moves use smooth (raised-cosine) hue windows. Skin protection attenuates saturation and hue moves inside the skin hue window. Gamut mapping reduces chroma (bisection in OKLCh) until the colour fits Display P3.
- **White balance shift**: a von Kries scaling in LMS between the reference white and a white shifted by the warmth/tint amounts (mired steps), applied before tone.
- **Sliders** map onto these parameters (`Adjustments.apply(to: LookParameters)`), so slider changes re-bake a cube: 33³ in ~2 ms for live preview drags, 65³ for export. Cubes are cached by `(look id, version, adjustments hash, size)`.

### 4.3 Preview look (viewfinder match)

Apple has no untone-mapped Bayer preview stream (RESEARCH §4). The preview path is:

```
AVCaptureVideoDataOutput (BGRA / 420f, display-referred, Apple tone)
  ─► display-to-scene transform (inverse sRGB + inverse of an estimated Apple tone curve, per device class)
  ─► same look function, baked into a 33³ preview cube (display-in domain)
  ─► Metal view (CIRenderDestination into a CAMetalLayer / MTKView)
```

- The preview cube = `look ∘ displayToScene`, baked once per look/adjustment change.
- `displayToScene` is calibrated in M3 on device: capture RAW + the simultaneous preview frame, develop the RAW with the neutral look, fit the 1D curves (+ optional 3×3) that make preview → neutral match, per device family. Ship defaults; store per-model overrides in a small JSON in the app.
- Exposure match: the preview and the develop both respect the capture EV; `meteringBias` per look is applied to AE so the RAW is exposed for the look.
- Quality tiers: `.nominal` full preview look; `.serious` thermal state → 17³ cube, lower preview resolution; `.critical` → plain preview.
- The same `displayToScene` transform develops processed-fallback captures (front cameras, lenses without RAW).

### 4.4 Rendering contexts

- One long-lived `CIContext` for previews (Metal device, `cacheIntermediates = false` for video), one for exports (`cacheIntermediates = true`), created once and shared. Never a context per render.
- Thumbnails and screen previews use `CIRAWFilter.scaleFactor`.
- `RenderQueue` actor serialises full-resolution renders.
- Consider the Extended Virtual Addressing entitlement if large RAW renders hit memory limits on device.

### 4.5 Regression checks

`DevelopCoreTests` evaluate the look functions directly (fast, deterministic):
- Neutral ramp: mid-gray output chroma (OKLab) < 0.012 for every look; whites below the "cream" cap (no yellow).
- Tone curve monotonic, black/white points within each look's target range.
- Skin patches (a set of light-to-deep sRGB skin tones): hue shift < 6° (OKLCh), chroma ratio within [0.8, 1.15].
- Highlights: scene-linear 4.0 (+4.5 stops) stays below 254/255 (roll-off, no hard clip).
- Look versions: published versions are frozen (hash of parameters is pinned in the test).

`DevelopKitTests` + `look-render --check` render fixtures (skipped if not fetched):
- Clipped pixel fraction ≤ the source's clipped fraction + 0.5%.
- Mean luminance within a band of the neutral develop (looks don't silently shift exposure).
- Neutral develop vs Cream colour cast on whole frames (mean a/b shift bounded).
- Optional golden images (256 px) with ΔE tolerance, refreshed on purpose with `--update-goldens`.

## 5. Library and storage (CaptureKit `PhotoStore`)

```
Application Support/Library/
  Photos/<uuid>/original.dng | original.exr | original.heic
               meta.json      capture date, device, lens, exposure, dims, source (camera/import/locked), burst id, state
               recipe.json    EditRecipe (look id + version, adjustments, crop, orientation, seed, schemaVersion)
  Cache/<uuid>/thumb.heic, screen.heic (+ recipe hash) — purgeable
  Trash/<uuid>/...            moved here on delete; `trashedAt` in meta.json
```

- Folder-per-photo is the source of truth; an in-memory index is built at launch (fast: meta.json only) and kept up to date. Atomic writes (`Data.write(options: .atomic)`), write the original first.
- Retention and trash purge run at launch and on backgrounding, never during capture.
- `isExcludedFromBackup` on originals only if the user turns off "Back up RAW originals".
- PhotoKit: export via `PHAssetCreationRequest` (`.photo` = rendered HEIF/JPEG, optional `.alternatePhoto` = DNG) with add-only authorisation. Import via `PHPickerViewController` / `fileImporter`.
- Locked Camera Capture: on launch, `LockedCameraCaptureManager.shared.sessionContentURLs` are ingested into the store and then invalidated.

## 6. Edit recipes and look versioning

```swift
public struct EditRecipe: Codable, Hashable, Sendable {
    var schemaVersion = 1
    var look: LookID; var lookVersion: Int
    var adjustments: Adjustments          // all sliders, 0 = look default
    var crop: CropRect?; var orientation: Orientation   // quarter turns + flips
    var grainSeed: UInt32
    var sharpen: SharpenLevel; var noiseReduction: NoiseReductionLevel
}
```

- Recipes are small JSON (`.sortedKeys`) so diffs and hashes are stable. Cache invalidation uses the recipe hash.
- `LookRegistry` holds every published version. Changing a look = adding a new version; the regression test pins old versions' parameter hashes, so they can't be edited by accident.
- Schema migrations are explicit (`schemaVersion`), tested with stored sample recipes.

## 7. Crash reporting (Sentry) — the app is free, so there is no StoreKit

- The app is free with no trial or purchase (SPEC §12), so there is no StoreKit, entitlement or paywall code.
- `sentry-cocoa` (SPM, `project.yml`), started first thing in `CameraApp.init` by `CrashReporting.start()`.
- DSN: build setting `SENTRY_DSN` → Info.plist key `SentryDSN`. The committed `Base.xcconfig` leaves it empty. TestFlight CI passes `SENTRY_DSN=…` on the `xcodebuild archive` command line from runner-local credentials; local Release builds can use the gitignored `Config/Local.local.xcconfig` filled from `daex secrets`. Never committed. Empty DSN → SDK not started.
- Starts only in Release builds on a physical device (`#if DEBUG || targetEnvironment(simulator)` → off), so Simulator and debug sessions never use quota.
- Options (free-tier safe): errors and crashes only. `tracesSampleRate = 0`, no profiling, replay sample rates 0, app-hang tracking off, no session tracking, no auto performance/network/file/Core Data tracing, no failed-request capture, no MetricKit, no logs, no screenshots or view hierarchy, `sendDefaultPii = false`, `maxBreadcrumbs = 20`. `environment = "testflight"`, `releaseName = bundleID@version+build`.
- Privacy manifest (`App/Resources/PrivacyInfo.xcprivacy`) declares Crash Data and Other Diagnostic Data, not linked, not tracking, for app functionality.
- The user switch in Settings › Privacy is read at launch (`UserDefaults` `crashReportsEnabled`, default on).
- Breadcrumbs only from our own events; no file names, paths or locations.
- Sentry free plan: one project per app in the `yoink-labs` org (Yoink guide).

## 8. Duo and adaptive layout (App `Duo/`, `Camera/`)

- `CameraLayoutKind` is chosen from the container size and reserved regions: `.fullScreen` (every screen and orientation) or `.tripod(fold:)` (half-folded, horizontal fold). No device-model checks.
- `GeometryProxy.reservedRegions(kind: .division)` → whether a fold is active and where; `.occlusion` → camera cutouts to keep controls clear of.
- Tripod: `ArrangementView(primary: { Viewfinder() }, secondary: { TripodControls() }).arrangementViewStyle(.split)`.
- Editor compare across the fold: `ArrangementView` with neutral vs graded renders.
- Subject preview / rear selfie: `.sceneAccessory { CameraCaptureAccessory(isEnabled:) { SubjectPreview(...) } }` on the camera screen. The accessory renders from the same preview pipeline (shared `PreviewFrameStore`), always as a mirror (`PreviewView(asMirror:)`: every frame flipped exactly once), with its own shutter and volume-button capture.
- All Duo APIs are behind `if #available(iOS 27.1, *)`; earlier OSes get the same full-screen layout.

### Viewfinder pipeline and diagnostics

- `AVCaptureVideoDataOutput` delivers preview-sized BGRA buffers (`deliversPreviewSizedOutputBuffers`, set explicitly), same field of view as the photo. `FrameHub` tags each frame with the camera that produced it (from its connection), counts delivered and dropped frames (`didDrop` with the drop reason) and fans out to streams.
- The camera model looks each frame (preview cube) into `PreviewFrameStore`; `PreviewRenderer` draws only when there is a new frame, size or transition. Mirroring follows the frame's own camera, so a stale frame is never flipped; a lens switch holds and blurs the old camera's last frame, then cross-fades to the new camera's first frame.
- The camera runs once onboarding has asked for access and not under the gallery/editor; becoming active retries a failed start. `CameraModel` runs starts and stops strictly in order (`reconcile()`), so a stop during a slow start can't leave a session running with no reader. A no-frames watchdog in `CameraController` restarts a stopped session, and re-attaches the video output (then restarts the session) if a running session delivers no frames for 2 s; recoveries are reported to Sentry (the first per launch as a warning event, with the counters). `-previewDebug` (Debug builds) shows the counters over the viewfinder.
- `ViewfinderGeometry` (pure, tested) places the frame and the photo; its `crop` goes into each capture's recipe as `crop` and `shotCrop` (what you see is what you get). `shotCrop` is the framing as shot: it doesn't count as an edit, and Revert returns to it; the RAW keeps the full sensor.
- Snapshots: the camera screen rendered with the mock source in every layout (iPhone sizes, Duo simulator closed/open/half-folded where the simulator allows, iPad).

## 9. Extensions (M7)

- **LockedCaptureExtension** (`LockedCameraCaptureExtension` + `LockedCameraCaptureUIScene`): reuses the camera screen from a shared `CameraUI` module (factored out of the app at M7) and `CaptureKit` with the session content URL as its store root. Low-memory mode: no full develops.
- **Controls** (WidgetKit extension): `ControlWidgetButton` performing a `CameraCaptureIntent` (`OpenCameraIntent`) shared by the app, the extension and the Action Button; App Shortcut provider.

## 10. Reliability and privacy

- Swift 6 language mode, strict concurrency, no force unwraps in capture/develop paths.
- One full-res render at a time; caches dropped on memory warning.
- One third-party SDK: Sentry (§7). Its traffic is the only network traffic. Privacy manifest declares required-reason APIs (file timestamps, UserDefaults, disk space); Sentry ships its own manifest.
- Crash data: Sentry, plus Apple's opt-in reports (Xcode Organizer).

## 11. Build and test

- `xcodegen generate` → `Camera.xcodeproj` (gitignored). `scripts/bootstrap.sh` runs it.
- `swift test --package-path Packages/DevelopKit` runs the look and pipeline tests on macOS.
- `swift run --package-path Packages/DevelopKit look-render …` renders fixtures and contact sheets.
- `xcodebuild -scheme CameraApp -destination 'platform=iOS Simulator,name=iPhone 17'` builds/runs the app with the mock source; same for the iPhone Duo simulator.
- iOS builds for TestFlight via Xcode Cloud (team `64PUT29XZ8`). Never submitted for App Store review without arul.
