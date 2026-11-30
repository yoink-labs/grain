# Grain: build plan

Milestones in order. Each has acceptance criteria; a milestone is done when all of them are met and summarised to arul (done / next / needs). Picture quality is the #1 priority, so the image pipeline and look harness come first and keep running as regression checks for the rest of the project.

Status key: ☐ not started · ◐ in progress · ☑ done

---

## M0 · Foundation ☑

Repo, build and test plumbing so every later milestone is fast to iterate on.

- Docs: SPEC, ARCHITECTURE, PLAN.
- `Packages/DevelopKit` (DevelopCore, DevelopKit, CaptureKit, `look-render`), Swift 6, iOS 18 / macOS 15.
- XcodeGen `project.yml` → iOS app `CameraApp` with brand config (`Config/Brand.xcconfig`, `AppBrand`).
- Mock capture source; app launches in the Simulator showing a mock viewfinder.
- Fixtures: `scripts/fetch-fixtures.sh` + `Fixtures/README.md` (source + licence per file); RAWs gitignored.

**Accept when**
- `swift build` and `swift test` pass for the package on macOS.
- `xcodegen generate && xcodebuild build` passes for iPhone simulator and iPhone Duo simulator.
- Renaming the app = editing `APP_DISPLAY_NAME` in one file.
- `scripts/fetch-fixtures.sh` re-runs idempotently with checksum verification.

## M1 · Image pipeline + look harness ☑ (looks accepted by arul on 30 Nov; will retune on his own RAWs)

- `DevelopCore`: colour math (transfer functions, OKLab/OKLCh, CAT), tone curve, colour grade, gamut mapping, look registry (`cream@1`, `punch@1`, `night@1`, `neutral@1`), recipes + adjustments, cube baking.
- `DevelopKit`: `RAWDecoder` (CIRAWFilter, RAW 9 when available), develop graph (halation, shaper + cube, resize, output sharpening, grain), encoders (HEIF/JPEG, Display P3, EXIF), stats (histogram, clipping, mean Lab).
- `look-render` CLI: render any DNG with any look/adjustments; `contact` mode writes before/after sheets (neutral vs each look) to `docs/look-tests/`; `check` mode runs fixture regression checks.
- Regression tests (ARCHITECTURE §4.5): neutral grays, skin hue, highlight roll-off, frozen look versions.

**Accept when**
- Every fixture renders in all four looks without errors; contact sheets committed under `docs/look-tests/`.
- Numeric checks pass: mid-gray chroma < 0.012 in every look; skin hue shift < 6°; no hard clip at +4.5 stops; tone curves monotonic.
- Output sharpening visible at 100% on exports (no halos at default).
- Full-res 12 MP develop < 1.5 s on an M-series Mac (proxy for device; real numbers in M3).
- **arul reviews the contact sheets** and signs off on the direction of Cream / Punch / Night (iterate here before building more UI).

## M2 · Camera core ◐ (AVFoundation source written and compiling for device: Bayer RAW → ProRAW → HEIF fallback, rotation coordinator, focus/exposure, interruption recovery; needs TestFlight device checks)

- `CameraController` actor (custom executor), `AVCaptureSource`, permissions, interruptions, runtime-error recovery.
- Bayer RAW capture on 1x / 0.5x / tele; processed fallback for front and non-RAW lenses (with badge).
- `PhotoStore` ingest (atomic original-first writes), quick develop thumbnail.
- Live preview in a Metal view with the selected look (initial uncalibrated `displayToScene`).
- Camera screen (compact layout): look strip, shutter, lens pills, last-shot thumbnail.

**Accept when**
- Runs in Simulator with the mock source end-to-end (capture → library → thumbnail with look).
- Unit tests: capture continuation resumes exactly once (success/error/cancel); store ingest is atomic (kill-simulation test); orphan cleanup.
- UI test on the simulator: launch → mock capture ×3 → three photos in the library.
- On device (TestFlight build): RAW DNGs are unprocessed Bayer, 0 crashes in a 200-shot session.

## M3 · Viewfinder match (device) ☐

- Calibration tool (debug-only screen): captures RAW + preview-frame pairs, fits `displayToScene` per device family, exports JSON.
- Ship calibrated defaults; per-look AE bias; thermal quality tiers.

**Accept when**
- On 2+ device families: mean ΔE2000 between the preview frame and the developed RAW (same look, downscaled) ≤ 5, and mean luminance difference ≤ 0.2 EV, on a 20-scene test set.
- Preview holds 30 fps at nominal thermal state.

## M4 · Camera chrome ◐ (Adjust sheet, Settings, Trash, level, EV pill, Night chip, toasts done; volume-button capture and low-storage pill pending)

Flash, aspect ratios (correct 9:16), timer 3/10 s, burst 3/5, grid, level, mute shutter (region-aware), EV compensation + tap/long-press AE/AF lock, volume-button / Camera Control shutter, Camera Control look picker + EV slider, macro toggle, default lens, mirrored front camera, Adjust sheet (Tone/Color/Texture + More), Night suggestion.

**Accept when**
- Each feature works with the mock source in Simulator and has a UI/unit test where testable (timer countdown, burst grouping, aspect crop in recipe, AE/AF lock state machine).
- Captured recipe reflects camera adjustments, aspect and look.
- VoiceOver walk-through of the camera screen passes (every control labelled).

## M5 · Gallery, editor, export ◐ (grid, viewer, editor, Photos export, import, onboarding done; free-form crop handles, multi-select and burst stacks pending)

Filmstrip + grid, viewer, editor (look switch, sliders, crop/rotate/flip, compare, undo/redo, look-version update), share, export JPEG/HEIF with size/quality, auto-export to Photos (+ optional DNG alternate resource), import from Photos/Files, Trash, retention policy, storage view.

**Accept when**
- Non-destructive: original bytes unchanged after any edit (hash test); recipe round-trips.
- Export matches the editor preview (ΔE ≤ 2 at the same size).
- Retention/trash purge logic unit-tested with an injected clock (no purge in the future, favourites exempt).
- 1,000-photo library scrolls at 60 fps in the grid (Simulator with generated library).

## M6 · iPhone Duo + iPad layouts ◐ (compact/wide/Seated layouts + subject-preview accessory scaffolded and verified in the Duo simulator)

Wide layout, Seated tripod layout (`ArrangementView` `.split`), Standing, subject preview (`CameraCaptureAccessory`), rear-camera selfie via direction coordinator, before/after across the fold, fold-aware controls (`ReservedRegion`), iPad.

**Accept when**
- Snapshot set of the camera, gallery and editor in: iPhone 17 / 17 Pro Max / 17e, iPhone Duo simulator (every pose the simulator offers), iPad. No letterboxing anywhere; no control inside an active division region.
- Pose changes don't restart the capture session (test via the layout model with simulated geometry).
- On a real Duo (TestFlight): subject preview, rear selfie and Seated mode verified; arul signs off.

## M7 · Capture extensions ☐

Factor `CameraUI` out of the app; Locked Camera Capture extension; Control Center control + `CameraCaptureIntent`; Action Button; App Shortcut; ingest of locked-session captures.

**Accept when**
- Builds and installs with all extensions; control appears in Control Center gallery in Simulator.
- On device: capture from Lock Screen → photo appears in the app library on next unlock; extension stays within memory limits over a 30-shot session.

## M8 · Crash reporting + privacy ◐ (Sentry wired, Release-on-device only, free-tier options, privacy manifest; DSN injected by CI)

The app is free (no trial, no purchase), so this milestone is Sentry and the privacy story. SDK wiring landed early so the first TestFlight build reports crashes.

- ☑ `sentry-cocoa` via SPM; `CrashReporting.start()` reads the `SentryDSN` Info.plist key from the `SENTRY_DSN` build setting and does nothing when it is empty.
- ☐ Sentry project for this app in the `yoink-labs` org; `SENTRY_DSN` stored in `daex secrets`; injected via `Config/Local.local.xcconfig` / Xcode Cloud env.
- ☐ Settings › Privacy "Send crash reports" switch; our own breadcrumbs (look change, capture, develop failure, pose change).
- ☐ dSYM upload from Xcode Cloud (Sentry auth token as an Xcode Cloud secret).
- ☐ Privacy manifest + App Store privacy label (Crash Data, Other Diagnostic Data; not linked, no tracking).

**Accept when**
- A forced test crash on a TestFlight build shows up in Sentry, symbolicated, with no PII.
- A build without a DSN makes no network requests (checked with the network inspector).

## M9 · Night burst-merge (optional) ☐

Spike → decide. Locked-exposure Bayer burst, alignment, robust merge, EXR original.

**Accept when**
- On a 15-scene night set, merged Night beats single-frame Night in blind review (arul) and shadow noise (measured) by a clear margin, and capture-to-ready ≤ 3 s. Otherwise: shelve, keep single-frame Night.

## M10 · Polish, performance, accessibility ☐

Onboarding, empty states, icon, haptics, Dynamic Type/Reduce Motion/Contrast, privacy manifest, thermal/memory hardening, launch time, crash-free soak tests, String Catalog review.

**Accept when**
- Cold launch to live viewfinder < 1 s on a recent iPhone.
- 0 crashes across a scripted 1-hour soak on device (capture, switch looks, gallery, export, pose changes on Duo).
- Accessibility audit (Xcode Accessibility Inspector) clean on every screen.

## M11 · TestFlight ☐

Xcode Cloud workflow, TestFlight internal group ("Yoink Internal"), test plan for arul (devices: Duo + one older RAW phone such as iPhone 13/14). No App Store submission until arul asks.

**Accept when**
- Build on TestFlight, test notes written, arul has a checklist of what to try on each device.

## Status log

- **2026-11-30.** Look rebuild after arul's review ("all look the same, not nice"). Found and fixed a base-pipeline bug: forcing the newest RAW decoder tinted every render green. Added an "iPhone default" benchmark tile to every sheet and a colour-accuracy check against Apple's decode. Base render now has stock-camera brightness and local contrast; Cream/Punch/Night rebuilt to be bold and distinct, with film-style density. Skin protection widened to cover deep and pale skin. Research notes in `docs/LOOK_RESEARCH.md`.
- **2026-11-30 (Duo RAWs).** Looks retuned on arul's five iPhone Duo wide RAWs (daylight portraits and landscapes; kept out of git in `Fixtures/duo/`). Fixed skin in shade turning grey or purple: the cube shaper is now log-spaced (≈2× the colour resolution around skin and shadow levels), skin is detected before the look's white balance with a wider saturation and hue window, and cool shadow tints skip warm low-chroma colours. Punch opens its shadows; Cream's whites soften from beige to cream on hazy skies; Night's cool shadows are gentler. All 16 public and 5 Duo fixtures pass.
- **2026-11-30 (later).** App UI built and checked in the Duo simulator: onboarding, camera chrome (Adjust sheet, Settings, Recently Deleted, level, EV pill, Night chip), gallery with day sections and favourites, filmstrip viewer, non-destructive editor on a fast edit session (looks, sliders, crop presets, straighten, rotate, flip, hold to compare, undo/redo), save to Photos, RAW import from Files and Photos.
- **2026-11-30 (M2 + polish).** Real camera: `AVCaptureSource` (camera actor on a serial executor; physical lenses; Bayer RAW default, ProRAW where a lens has no Bayer, processed HEIF otherwise). Night chip now gated on real metering (scene EV from auto-exposure, show ≤ 6 / hide ≥ 7 after 2 s), and the mock reports each fixture's EXIF exposure so it's testable. UI: the viewfinder fills the whole screen (true frame over a blurred live backdrop where filling would crop too much); on the Duo outer display all controls live in the right rail; editor gets a compact one-slider panel and a side action rail; status bar hidden on every screen so nothing collides with the Duo status island. Sentry tightened (Release on device only, `testflight` environment, 20 breadcrumbs, no hangs) plus a privacy manifest.
- **2026-11-29 (later).** arul's decisions: fully free (trial/unlock dropped; M8 is now crash reporting), RAWs kept forever by default, a tappable Night chip in low light, Sentry required. Docs updated; Sentry SDK wired (off without a DSN).
- **2026-11-29.** M0 done. M1 built: DevelopCore look engine (Cream/Punch/Night/Neutral @1), DevelopKit Core Image pipeline, `look-render` harness (render/contact/check/probe), 16 licensed fixtures, contact sheets in `docs/look-tests/`, 14 look regression tests + 12 pipeline/store tests, all 16 fixture checks pass. Full-res 12 MP develop ≈ 0.8 s on an M-series Mac. iOS app runs in the iPhone Duo simulator with the mock camera: capture → library → gallery works; Duo closed/open/Seated layouts verified (`docs/layout/`). Xcode 27.2 does ship an iPhone Duo simulator with fold/posture control.

---

## What we need from arul (running list)

1. Review M1 look contact sheets (`docs/look-tests/`) and give direction.
2. ~~SPEC §18 open questions~~ answered 29 Nov (free, keep forever, Night chip, Sentry). Still open: App Store subtitle.
3. Later: a few of his own iPhone/Duo DNGs (daylight people, foliage, night street, lamp-lit room): the best fixtures, no licensing questions.
4. Later: App Store Connect app record (bundle id `dev.yoinklabs.filmcam`, free, no in-app purchases), TestFlight group, Xcode Cloud connection.
5. Later: a Sentry project for the app (or OK for me to create it on the free plan) and its DSN in `daex secrets` as `SENTRY_DSN`.
