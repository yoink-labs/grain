# Grain: product spec (v1)

Source of truth for requirements is [PRODUCT_BRIEF.md](PRODUCT_BRIEF.md). This spec turns the brief, [RESEARCH.md](RESEARCH.md) and [MVP.md](MVP.md) into every screen, flow and setting. Architecture lives in [ARCHITECTURE.md](ARCHITECTURE.md), milestones in [PLAN.md](PLAN.md).

"Grain" is a working name. Every user-facing occurrence comes from one place (`APP_DISPLAY_NAME` in `Config/Brand.xcconfig`, read in code through `AppBrand`). In this document, **Grain** means "the app".

Verified against the iOS 27.2 SDK (Xcode 27.2, 29 Nov 2026): `ArrangementView` + `.split`/`.overlay` styles (iOS 27.1), `ReservedRegion` kinds `.division`/`.occlusion` (27.1), `CameraCaptureAccessory` + `.sceneAccessory` (27.1/27.0), `AVCaptureDeviceDirectionCoordinator` (AVKit, 27.1), `CIRAWDecoderVersion9` (27.0), `CIRAWFilter.highlightRecoveryEnabled` (26.0), `LockedCameraCapture`, `CameraCaptureIntent`, `AVCaptureIndexPicker`/`AVCaptureSlider` (Camera Control), `AVCaptureEventInteraction` (volume-button shutter). Xcode ships an **iPhone Duo simulator** device type.

---

## 1. Principles

1. **Pictures look great.** Every decision yields to image quality. Each look is tuned on real iPhone RAW and checked by numbers (neutrals, skin, clipping) plus visual review.
2. **What you see is what you get.** The viewfinder shows the selected look live, at the selected exposure. The captured file never comes out noticeably brighter, darker, warmer or more saturated than what you framed.
3. **Point, shoot, pick a look.** The default screen has one decision on it: Cream, Punch or Night. Everything else is one tap away and never in the way.
4. **Premium and quiet.** Black chrome, thin type, one warm accent colour, no gradients or stickers. It should feel like a good camera, not a filter app.
5. **Never letterbox.** Every layout is built for its container: compact phone, Duo outer display, Duo inner display (flat or folded), iPad.
6. **Never lose a photo.** Capture writes the RAW to disk first and develops later. A crash or kill after the shutter never loses the shot.
7. **Free, no account, no tracking.** The whole app is free: no trial, no paywall, no purchase, no ads. The only network traffic is Sentry crash and error reports (§12).

## 2. Platforms and devices

| | Support |
|---|---|
| OS | iOS / iPadOS 18.0+. Duo features need iOS 27.1. The RAW 9 decoder is used on iOS 27+, with a fallback to the newest decoder in `supportedDecoderVersions`. |
| iPhone | Any iPhone that can capture Bayer RAW on at least the 1x camera (iPhone 12 and later in practice). Lenses without RAW use the processed fallback (§6.4). |
| iPhone Duo | First-class: outer display, inner display flat, inner display half-folded (Seated, Standing), flipped rear-camera selfie. |
| iPad | Wide layout (same as the Duo inner display). Rear camera only where RAW is supported; otherwise processed fallback. |
| Orientation | Camera UI: controls rotate in place (icons counter-rotate), layout stays put, as in Apple Camera. Gallery/editor/settings: all orientations. |
| Language | English first. All strings go in a String Catalog from day one. |

## 3. Information architecture

```
Camera (root, always first)
├── Look strip: Cream · Punch · Night
├── Top bar: flash · timer · aspect · Live/Adjust · settings
├── Adjust sheet (Tone · Color · Texture sliders, camera defaults)
├── Last-shot thumbnail → Gallery
└── Settings
Gallery
├── Filmstrip (default) ↔ Grid
├── Photo viewer → Editor (look, Tone/Color/Texture, crop/rotate/flip, compare)
├── Share / Export / Delete
├── Import (Photos / Files)
└── Trash
Onboarding (first launch: camera + optional Photos permission, 2 screens)
```

No tab bar. The camera is the app; the gallery is a full-screen cover from the camera and dismisses back to it.

## 4. The camera screen (compact iPhone, and Duo closed)

### 4.1 Layout, portrait

```
┌──────────────────────────────┐
│ ⚡︎  ◷  4:3          ☰   ⚙︎     │  top bar over a soft gradient
│                              │
│   live viewfinder fills the  │  whole screen is camera: never a
│   whole screen (selected     │  black bar
│   look, live)                │
│     ⊕ focus/exposure         │
│    Cream   ·Punch·   Night    │  look strip, selected = cream accent
│   .5   [1×]                   │  lens pills (tele if present)
│  ▣          ◯          ⇄      │  last shot · shutter · lens/front
└──────────────────────────────┘
```

- **The whole screen is camera.** When filling the screen crops the photo frame by at most 20% (Duo outer display at 4:3, 3:2 and 16:9 on phones), the viewfinder fills it edge to edge. Otherwise (4:3 or 1:1 on a tall phone) the true photo frame sits at full width and the rest of the screen shows a blurred, darkened copy of the live feed. Chrome floats on soft gradients, never on black bars, and never straddles an edge.
- **Side rail.** When the screen reserves a side strip (the Duo outer display's status island and camera; a phone held sideways), every top-bar control, the lens pills and the flip button move into a vertical rail in that strip, starting below the island; the bottom keeps only looks, last shot and shutter.
- **Viewfinder** 4:3 by default. 9:16 and 16:9 follow device orientation: holding the phone upright and choosing 16:9 gives a vertical 9:16 photo.
- **Look strip**: three words, centred, the selected one in the accent colour with a small dot. Tap a word, or swipe left/right anywhere on the viewfinder. Each change shows a 0.6 s centred label ("Punch") and a light haptic. The preview changes look on the next frame.
- **Shutter**: 72 pt ring. Press = capture. Press-and-hold does nothing in v1 (no video, no accidental burst). While a timer runs, the ring becomes a countdown; tap again to cancel.
- **Last-shot thumbnail**: shows the developed thumbnail (quick develop) within 300 ms of capture, with a subtle "developing" shimmer until the full render is cached.
- **Lens control**: pills for `.5`, `1×` and the tele factor (e.g. `4×`) for each physical camera present. A lens that cannot capture RAW shows a small "no RAW" glyph; tapping it explains once: "This camera doesn't record RAW on this iPhone. Grain will develop its processed photo instead, with less latitude." It stays usable (processed fallback, §6.4). Front camera via the flip button.
- **Night chip**: in low light a small moon chip appears at the leading end of the top bar (like the iOS Camera's Night mode button). Tap it to switch to Night; it turns cream while Night is on, and tapping it again goes back to the previous look. It never switches by itself (§7.3).
- **Top bar**: flash (Off / Auto / On; hidden where flash + RAW is unsupported), timer (Off / 3 s / 10 s), aspect (4:3 / 3:2 / 1:1 / 16:9), **Adjust** (sliders icon, glows when the look is modified), Settings (gear). Burst lives under the timer menu (Off / 3 / 5) to keep the bar short.
- **Exposure and focus**:
  - Tap: focus + expose at that point, show reticle; reticle fades after 2 s.
  - Drag up/down anywhere after a tap (or on the reticle's sun handle): exposure compensation in 1/3 EV steps, ±3 EV (clamped to device range). Value pill shows "+0.7".
  - Long-press (0.5 s): AE/AF lock. Yellow-cream "AE/AF LOCK" pill at the top of the viewfinder. Tap anywhere else to unlock.
  - EV is reset when the app goes to the background longer than 3 minutes (setting: "Preserve exposure").
- **Grid** (rule of thirds) and **level** (horizon line that turns accent-coloured within ±1°, and a top-down "bubble" when pointing down) are optional overlays.
- **Status**: thermal or storage warnings appear as a small pill under the top bar; they never cover the frame.

### 4.2 Layout, landscape (phone rotated)

The layout stays in portrait. Icons, the look-strip labels and the thumbnail rotate 90° in place with a spring. The level and aspect masks follow the device orientation (via `AVCaptureDeviceRotationCoordinator`).

### 4.3 Capture feedback

- Shutter sound obeys the ring/silent switch, plus a "Mute shutter" setting where allowed by region. (Japan/Korea: sound is forced; the toggle is hidden there.)
- A 120 ms viewfinder dim and a light haptic on every capture. Burst: a counter "2/5".
- The shutter is ready again as soon as the RAW buffer is received (target < 400 ms between Bayer RAW shots on a recent iPhone). Development is never on the critical path.

### 4.4 Adjust sheet (for people who want more)

A half-height sheet over the bottom of the camera (the viewfinder stays live above it, showing the change). Three segments, each with 2–4 sliders. Values are relative to the look (0 = the look as designed). Double-tap a slider to reset it. "Reset to look" resets all of them.

| Segment | Slider | Range | Effect |
|---|---|---|---|
| Tone | Exposure | ±2 EV (0.1) | Develop exposure (on top of capture EV) |
| | Contrast | −100…+100 | Mid-tone slope |
| | Highlights | −100…+100 | Shoulder: negative = more roll-off / recovery |
| | Shadows | −100…+100 | Toe: positive = more shadow detail |
| Color | Warmth | −100…+100 | White-balance shift along blue↔amber (≈ ±1500 K) |
| | Tint | −100…+100 | Green↔magenta |
| | Saturation | −100…+100 | Chroma, skin-protected |
| | Split | −100…+100 | Strength of the look's highlight/shadow colour split (0 = look default, −100 = none) |
| Texture | Grain | 0…100 (look default 18–30) | Grain amount |
| | Grain size | Fine / Medium / Coarse | |
| | Halation | 0…100 | Warm glow around bright lights |
| | Fade | 0…100 | Extra black lift |

Extra toggles (bottom of the sheet, under "More"):
- **Sharpen**: Low / Standard (default) / High (output sharpening strength).
- **Noise reduction**: Auto (default: per look and ISO) / Low / High.
- **Highlight recovery**: on by default where `CIRAWFilter.isHighlightRecoverySupported`.

Camera adjustments are saved per look and apply to the next shots (they are copied into each photo's recipe at capture). A small dot on the Adjust icon and next to the look name means "modified".

## 5. iPhone Duo

The Duo has three surfaces we design for: (1) the compact **outer display**, (2) the **inner display** flat, and (3) the inner display's **two halves** when half-folded. All layouts come from size classes, container geometry and `ReservedRegion`s; we never check the device model, and never use `userInterfaceIdiom` to choose a layout.

Camera directions come from `AVCaptureDeviceDirectionCoordinator` (one per display view): it tells us which cameras face the person looking at a given view, so the app can pick the right camera and decide when to mirror.

### 5.1 Poses

| Pose | What the person sees | Grain layout |
|---|---|---|
| **Closed** | Outer display only, rear cameras face away | The compact phone layout (§4). Identical behaviour. |
| **Open, portrait** (flat, inner display, held upright) | Large, nearly square display | **Wide layout** (§5.2): full-bleed viewfinder, right-hand control rail (in reach of the right thumb), look strip on the rail, filmstrip of last shots on the left edge (collapsible), live histogram optional. |
| **Open, landscape** | Wide display | Wide layout with the rail on the trailing edge; viewfinder takes the rest at the chosen aspect, sized to the largest fit. Leftover space hosts the filmstrip, never black bars. |
| **Seated** (half-folded, lower half on a table) | Top half upright, bottom half flat | **Tripod layout** (§5.3) via `ArrangementView` `.split`: viewfinder on the top half; shutter, look picker, timer, burst and filmstrip on the bottom half. Default timer is suggested (3 s) in this pose. |
| **Standing** (half-folded tent, outer display toward the user) | Outer display | Compact layout on the outer display, with a larger shutter and the timer pinned visible (hands-free shooting). |
| **Flipped rear-camera selfie** (open, rotated so the rear cameras face you) | You look at the outer display | **Rear selfie** (§5.5): the outer display, via `CameraCaptureAccessory`, shows a mirrored, graded live preview with a shutter and timer. |

When the fold is active (`ReservedRegion.Kind.division` with `isActive`), no control, text or the focus reticle may sit inside the division region; the viewfinder image may cross it only in flat poses.

### 5.2 Wide layout (Duo open, iPad)

```
┌─────────────────────────────────────────────┬──────┐
│▣                                            │  ⚙︎   │
│▣                                            │  4:3 │
│▣            live viewfinder                 │  ◷   │
│▣         (largest fit at aspect)            │  ⚡︎   │
│▣                                            │Cream │
│▣  ← filmstrip (last 12, collapsible)        │Punch │
│                                             │Night │
│                                             │  ◯   │
│                                             │ .5 1×│
└─────────────────────────────────────────────┴──────┘
```

- The control rail is 96 pt wide, vertical, with icon + short label for each item (Apple's guidance for vertical bars). Long-press any rail item for its menu.
- The Adjust sheet becomes a side panel that slides in from the rail, leaving the whole viewfinder visible. In flat poses on the Duo this is the best place to tweak sliders with live feedback.
- **Compare** (rail toggle, Duo and iPad): splits the viewfinder into "Neutral" (our neutral develop, no look) and the selected look, so you can see what the look is doing. On a half-folded Duo this is placed across the fold (see 5.4).

### 5.3 Seated tripod layout

```
┌───────────────────────────┐  top half (primary)
│     live viewfinder       │
│  (fills the half at       │
│   chosen aspect)          │
╞═══════════ fold ══════════╡
│ Cream · Punch · Night     │  bottom half (secondary)
│ ◷ 3s   ▣▣▣ 5      .5 1×   │
│            ◯              │  big 88 pt shutter
│ ▣ ▣ ▣ ▣ ▣  (filmstrip)    │
└───────────────────────────┘
```

- Built with `ArrangementView(primary: viewfinder, secondary: controls).arrangementViewStyle(.split)`. When the device unfolds, the same view tree reflows into the wide layout without restarting the session.
- Tapping a filmstrip shot opens a review of it on the bottom half while the viewfinder stays live on top (like Apple Camera's split behaviour).
- Volume buttons and a Bluetooth/remote shutter (via `AVCaptureEventInteraction`) work here too.

### 5.4 Duo-only features

1. **Subject preview (outer display).** While you shoot from the inner display with the rear cameras, the outer display faces your subject. Grain attaches a `CameraCaptureAccessory` (`.sceneAccessory`) that shows the **graded** live preview (the look, not Apple's look) so the subject sees the actual photo. Shows the timer countdown in large numerals during a timer shot, and a "smile" flash at capture. Toggle in the rail (on by default, remembered). The system decides when the accessory is shown (inner display fullscreen with an active capture session).
2. **Rear-camera selfie.** Detected when the direction coordinator for the outer display reports the rear camera as forward-facing. The accessory switches to an interactive mirrored preview with a shutter button and timer; the inner-display UI shows "Shooting from the outer display". Photos are saved unmirrored (mirroring is preview-only), unless "Mirror selfies" is on.
3. **Before/after across the fold.** In the editor on an open Duo, Compare places the neutral develop on one side of the fold and the graded photo on the other (`ArrangementView` `.split`). Flat: side by side with a draggable divider.
4. **Seated tripod mode** (§5.3), with a suggested 3 s timer and a bottom-half filmstrip.
5. **Front cameras.** The Duo's virtual front camera, or explicitly `.builtInOuterUltraWideCamera` / `.builtInInnerUltraWideCamera` (square sensors; use `dynamicAspectRatio` to fill the display). These don't capture Bayer RAW (assumption to verify on device), so they use the processed fallback (§6.4) with the look still applied live and on the file.

### 5.5 Rotation and preview

- Adopt `AVCaptureDeviceRotationCoordinator` for preview and capture angles; disable automatic sensor-orientation compensation where Apple's Duo guidance says to.
- Mirror the preview whenever the active camera faces the person looking at that view (direction coordinator), never otherwise.

### 5.6 Verification

The iPhone Duo simulator exists in Xcode 27.2. We use it for layout snapshots of every pose the simulator can produce (closed/open; half-folded if the simulator exposes a hinge control). `CameraCaptureAccessory` and direction coordinators need a real Duo (TestFlight); the code paths are behind protocols so the layouts still render in the simulator with the mock source.

## 6. Capture

### 6.1 Formats

- **Default and v1 only: single-frame Bayer RAW (DNG)** from `AVCapturePhotoOutput`, on the physical wide (1x), ultra-wide (0.5x) and telephoto cameras. 12 MP on current iPhones. No Apple fusion.
- **Processed companion**: none by default (saves time and space). The DNG embeds a small preview for system thumbnails.
- **ProRAW** (multi-frame, Pro models): not in v1 (it carries Apple's fusion). Kept in the architecture as a capture option for later.
- **Night burst-merge** (§6.5): optional milestone, after v1 looks are signed off on device.

### 6.2 Exposure

- Continuous auto exposure and focus by default, with the point of interest from taps.
- Exposure compensation maps to `AVCaptureDevice.setExposureTargetBias`. Develop exposure (Adjust sheet) is separate and applied in development.
- Look-aware metering: Night biases AE −0.3 EV to protect lamps; Cream and Punch use 0. (Stored per look, tuned on device.)
- Flash: Off / Auto / On where `supportedFlashModes` allows it with RAW.

### 6.3 Shooting modes

- **Timer**: 3 s or 10 s. Countdown on the shutter ring, on the subject preview (Duo), and a soft tick every second (muted with the shutter).
- **Burst**: 3 or 5 frames as fast as the RAW pipeline allows, each saved as its own photo, grouped with a shared burst id (the gallery shows a stack badge). Combines with the timer.
- **Macro**: when the device offers auto macro on the ultra-wide, show a macro toggle as Apple Camera does.
- **Volume buttons / Camera Control press**: capture (via `AVCaptureEventInteraction`).
- **Camera Control** (iPhone 16 and later): an `AVCaptureIndexPicker` "Look" control (Cream / Punch / Night) and an `AVCaptureSlider` for exposure compensation, plus the system zoom slider.

### 6.4 Processed fallback

Cameras that can't record RAW (front cameras, some ultra-wides, Duo inner/outer front cameras) capture a HEIF with the least Apple processing available (`photoQualityPrioritization = .speed`). We develop it through the same look, starting from an estimate of scene-linear (the same display-to-linear transform the live preview uses). The photo gets a "Processed" badge in the gallery. It is never presented as RAW.

### 6.5 Night burst-merge (optional milestone)

For Night, capture 4–8 Bayer frames with locked exposure and ISO, align them (translation + small rotation, on low-res luminance), and merge in scene-linear with a robust per-pixel weight (reject motion). Store the merged result as a scene-linear half-float OpenEXR next to frame 1's DNG; the recipe points at the merged file. Goal: cleaner shadows at the same shutter speed, lamps keep their colour. Ship only if it is clearly better on device and stable.

### 6.6 Metadata and location

- DNG keeps full EXIF (lens, ISO, shutter, aperture). Exports copy EXIF and add `Software = <display name> <version>` and the look name in the description.
- Location: off by default. "Save location" setting asks for When-In-Use permission, then writes GPS into the DNG and exports.

## 7. The looks

All looks are our own. Never use trademarked film names in code, UI, metadata or marketing.

All looks share one pipeline (ARCHITECTURE §4): scene-linear RAW → (halation) → white balance shift → filmic tone curve (toe + shoulder) → colour in OKLab (split tone, hue-selective shifts, saturation with skin protection) → gamut mapping → (resize) → output sharpening → grain → encode. Each look is a versioned parameter set; editing a look never changes old photos (§9.3).

### 7.1 Cream (default, daylight)

Sunny and nostalgic. Clearly a look, not a correction.

| Property | Target |
|---|---|
| Brightness | stock-camera brightness (+0.75 EV rendering exposure over scene-linear) |
| White balance | ~11 mired warmer than as-shot, a touch magenta, never green |
| Black point | matte lift to ~13/255; contrast in the mids (slope 0.20) keeps it from reading as haze |
| Highlights | long soft shoulder from +0.7 stops, peak ~245/255; clouds and whites turn cream (OKLab b up to 0.035, never yellow), but a bright hazy sky stays off-white rather than beige |
| Split tone | highlights cream (HSL ~50°, amount 0.02), shadows soft teal (HSL ~195°); skin excluded from both, warm colours in shade excluded from the teal |
| Colour | greens nudged toward teal, lemon yellows warmed, blues held so skies stay blue under the warm tint; overall saturation −4; density 0.25 |
| Texture | local contrast 0.10; grain 4 at ISO ≤ 100, +3 per stop; warm halation on bright highlights |

### 7.2 Punch (rich daylight)

Vivid and crisp: bolder than the stock camera, never neon.

| Property | Target |
|---|---|
| Brightness | +0.7 EV rendering exposure |
| White balance | as-shot, slight cool tint |
| Black point | ~3/255, clean; shadows open gently (shallower slope for 1.1 stops below mid-gray) so faces in shade against a bright sky aren't crushed |
| Contrast | strongest of the three (slope 0.27 display units per stop) |
| Highlights | shoulder from +0.6 stops, peak ~246/255; bright colours keep a little more saturation (hue preservation 0.3) so pale skin in sun isn't bleached |
| Colour | saturation +28, reds +18, blues +20 and darker, greens +12, oranges −8 (no sunburn); density 0.45 so rich colours read deep, not neon |
| Texture | local contrast 0.25, sharpening 0.6, no grain at base ISO, no halation |

### 7.3 Night (clean low light)

Moody and clean.

| Property | Target |
|---|---|
| Brightness | +0.35 EV: keeps night as night |
| White balance | ~8 mired cooler than as-shot |
| Black point | ~2/255: deep, clean blacks; shadow detail held by the toe |
| Highlights | strongest shoulder (from +0.5 stops): lamps roll off and keep their colour |
| Colour | cool blue-teal shadows (HSL ~210°, amount 0.016), warm lamp highlights (~42°), lamp ambers +10, sodium-green murk −25; skin fully protected from the cool white balance and shadow tint, including skin in shade; density 0.3 |
| Noise | stronger luminance NR from the RAW decoder, scaled by ISO |
| Texture | local contrast 0.12; grain 4 at ISO ≤ 100, +3 per stop; warm halation on the brightest lights |
| Suggestion | when the scene meters as low light (scene EV₁₀₀ from the exposure auto-exposure chose, `log2(N²/t) − log2(ISO/100)`, at or below 6, held for 2 s), the Night chip (§4.1) fades in; it fades out after the scene stays above EV 7 for 2 s. Daylight (EV 10–15) never shows it. Thresholds are first guesses from fixture EXIF, to tune on device. One tap switches to Night, another goes back. Never switches automatically. Hidden while Night is already the chosen look unless it was picked from the chip. Can be turned off in Settings › Camera. |

### 7.4 Neutral (internal)

A no-look develop (standard tone curve, no colour moves, no grain) used for Compare and as the regression baseline. Not shown in the look strip.

### 7.5 Skin (all looks)

Skin is detected once per pixel on the camera's own colour, before any look's white balance: OKLCh hue 34–86° at full weight (fading to zero 22° outside), saturation (C/L) from about 0.03 (skin in open shade) to 0.18. Looks keep the camera's white balance on skin (Cream still warms it by half), and the cool shadow tints skip skin and any warm colour with measurable chroma. Tuned on arul's iPhone Duo portraits in harsh sun and open shade (30 Nov).

## 8. Gallery

### 8.1 Browse

- **Filmstrip** (default): one large photo, swipe between photos, a thin scrubber of thumbnails at the bottom. On wide layouts the scrubber becomes a vertical rail.
- **Grid**: 3/4/5 columns (pinch to change; more on wide layouts). Burst stacks show a count badge; Processed photos show a small badge.
- Sorted by capture date, newest first. Header: "Today", "Yesterday", dates.
- Empty state: a short line and a "Take a photo" button (back to camera), plus "Import RAW".
- Photos render from a cached developed preview (screen size), regenerated in the background when a recipe or look version changes.

### 8.2 Photo actions

Top bar: back, info (EXIF, look + version, file sizes), favourite (heart, filter in grid). Bottom bar: **Edit**, **Share**, **Export**, **Delete**.

- **Share**: renders with the current export settings, then the share sheet (also offers "Share RAW (DNG)").
- **Export**: saves the developed JPEG/HEIF to Photos (add-only permission). Option "Save RAW too" adds the DNG as an alternate resource on the same Photos asset.
- **Delete**: moves to Trash (with undo toast). Deleting a photo never deletes what was already exported to Photos.
- Multi-select in grid: share, export, delete, change look for all.

### 8.3 Editor (non-destructive)

- Look picker at the top (Cream / Punch / Night), live.
- **Short screens** (under 760 pt tall, e.g. the Duo outer display): tools collapse to one row of parameter chips and a single slider (Photos-style); crop presets plus one row of straighten, rotate and flips. On the Duo outer display, Done / Undo / Redo / More / Cancel move into the side strip so the photo gets the height. The "Hold to compare" label is a dark pill on the photo.
- All screens hide the status bar, so nothing collides with the Duo outer display's status island.
- The same Tone / Color / Texture sliders as the camera's Adjust sheet, plus **Crop** (free, 4:3, 3:2, 1:1, 16:9, 9:16; straighten ±15°), **Rotate 90°**, **Flip horizontal / vertical**.
- **Compare**: press-and-hold the photo to see the neutral develop; on wide layouts, a split view (Duo: across the fold).
- **Undo / Redo** (unlimited within the session), **Revert to original** (look default at capture time).
- **Look updates**: if a newer version of the look exists, a small "Updated look available" row offers "Use new version" (re-renders; undoable). Old photos never change silently.
- Edits save to the recipe immediately (debounced 300 ms); there is no Save button. Cancel = undo to the state when the editor opened.

### 8.4 Import

- From Photos (`PHPickerViewController`, RAW/DNG filter) and Files (`.dng` and Apple ProRAW). The original is copied into the library.
- iPhone RAW is the supported case. Other DNGs that `CIRAWFilter` decodes work as a bonus; files it can't decode are rejected with a clear message ("This RAW format isn't supported"). We never pretend they work.
- Imported photos default to Cream (or the last-used look) and get an "Imported" badge in info.

### 8.5 Trash and retention

- **Trash**: deleted photos stay 30 days, then are purged. Restore or delete permanently, one by one or all.
- **Retention setting** (Settings › Library):
  - **Keep RAW originals forever** (default; nothing is ever removed unless the user deletes it).
  - **Move originals to Trash after 30 days**: photos older than 30 days go to Trash automatically, unless favourited. Requires auto-export to be on, or shows a warning ("Photos you haven't exported will be lost after 60 days").
- **Storage**: Settings shows the library size, Trash size and free space. At first capture after the library passes 5 GB, a one-time card explains the retention options.
- A purge never runs while the app is in a capture flow; it runs at launch and on backgrounding.

## 9. Export, files and storage

### 9.1 Export settings (Settings › Export)

| Setting | Options | Default |
|---|---|---|
| Format | HEIF / JPEG | HEIF |
| Quality | High (0.92) / Medium (0.85) / Small (0.75) | High |
| Size | Full / 4096 px long edge / 2048 px | Full |
| Colour | Display P3 (always); HEIF 10-bit when "HEIF 10-bit" is on (off by default for compatibility) | |
| Auto-export to Photos | On / Off | Off, offered during onboarding |
| Save RAW to Photos with export | On / Off | Off |

Output sharpening is applied after resizing, tuned for the output size, on every export.

### 9.2 Library storage (in-app)

- Each photo is a folder in Application Support: the original (DNG, or EXR for a merged night shot, or HEIF for processed fallback), `recipe.json`, `meta.json`, and cached renders (thumbnail + screen preview) that can be deleted and regenerated.
- Writes are atomic. A capture writes the original first, then metadata; a half-written folder is cleaned up at next launch.
- Originals are included in device backups (iCloud/computer) by default; a setting "Back up RAW originals" can exclude them to save iCloud space.

### 9.3 Recipes and look versions

- Each photo's `recipe.json` stores: look id + **look version**, all slider values, crop/rotation/flip, grain seed, sharpening/NR options, schema version.
- Looks are published in versions (`cream@1`, `cream@2`, …). All published versions ship forever, so any photo renders identically years later. New photos use the newest version.

## 10. Settings

Grouped list, opened from the camera's gear (sheet on compact, popover/side panel on wide).

- **Camera**: default lens (0.5x / 1x / last used), mirror front camera, mute shutter (where allowed), grid, level, volume buttons capture, save location, preserve exposure, Night chip (on by default).
- **Export**: §9.1.
- **Library**: retention (Keep forever / Trash after 30 days), trash, storage use, back up RAW originals.
- **Privacy**: "Send crash reports" (on by default; turning it off stops Sentry for the next launch).
- **About**: version, what's new, privacy summary, acknowledgements (Sentry SDK licence), contact/support link, rate the app.

## 11. Capture extensions

| Entry point | Behaviour |
|---|---|
| **Lock Screen** (Locked Camera Capture extension) | Opens Grain's own capture UI over the lock screen: viewfinder with live look, shutter, look strip, lens, flash, timer. Captures DNGs into the session content directory. No gallery access beyond the shots from this session. The app ingests them on next launch (develop + optional auto-export). |
| **Control Center** | A control (`ControlWidget`) "Grain Camera" whose action is a `CameraCaptureIntent`: launches the locked extension when locked, the app when unlocked. |
| **Action Button** | Same capture intent, available as the Action Button "Camera" control; also an App Shortcut "Take a photo with Grain". |
| **Camera Control** | When assigned to Grain, the press opens Grain; inside the app, the Look picker and exposure slider controls (§6.3). |

The extension shares the camera and develop code with the app (shared package) and keeps memory low: the quick preview uses the screen-size develop; full develops happen in the app.

## 12. Price, crash reporting and privacy

- **Free.** No trial, no paywall, no in-app purchase, no subscription, no ads, no account. Every feature works for everyone, forever. No StoreKit code ships in v1.
- **Crash and error reporting: Sentry** (Yoink Labs org, one project for this app, free plan). Errors and crashes only: no performance tracing, no profiling, no session replay, no screenshots or view hierarchy, no default PII (`sendDefaultPii = false`), no user id, no app-hang reports (to stay inside the free plan). Runs only in Release builds on a real device (TestFlight); never in Debug or the Simulator.
- The DSN is injected at build time and is never committed; with an empty DSN the SDK is not started (local and CI builds without it work the same).
- Breadcrumbs are kept to app events we write ourselves (look change, capture started/finished, develop failed, pose change), never file names, locations or photo contents.
- **App Store privacy label**: Diagnostics → Crash Data and Other Diagnostic Data, not linked to the user, not used for tracking. Everything else: not collected. The privacy manifest declares the Sentry SDK and required-reason APIs.
- Settings › Privacy has a "Send crash reports" switch (§10).

## 13. Onboarding and permissions

1. Screen 1: name, one photo per look, "Continue".
2. Camera permission (system prompt). If denied: a calm full-screen card with "Open Settings".
3. Screen 2 (optional): "Save finished photos to your library automatically?" → Turn on (requests add-only Photos access) / Not now.
4. Straight into the camera. Location is only asked when the user turns on "Save location".

## 14. Accessibility

- Every control has a VoiceOver label, value and hint ("Look, Cream, 1 of 3. Swipe up or down to change."). The look strip is an adjustable element.
- Shutter is reachable by VoiceOver double-tap, volume buttons and Camera Control.
- Dynamic Type everywhere outside the viewfinder chrome; the chrome supports the Large Content Viewer (long-press shows a large label).
- Reduce Motion: no spring rotation or look-change label animation; cross-fades only.
- Reduce Transparency: solid backgrounds behind chrome.
- Increase Contrast: chrome labels move from 60% to 100% white; the selected look gains an underline in addition to colour.
- Colour is never the only signal (lock state has text, the level has a shape change).
- Haptics on capture, look change, AE/AF lock, level reached.
- The level and grid have VoiceOver announcements ("Level").

## 15. Edge cases

| Situation | Behaviour |
|---|---|
| Camera permission denied / restricted | Full-screen explanation + Open Settings. Gallery still works. |
| Photos permission denied (add-only) | Export/auto-export show "Allow adding to Photos" with Open Settings; photos remain in the app. |
| No RAW on a lens | Processed fallback with badge (§6.4). |
| Device can't capture RAW at all | Whole app runs in processed mode with an explanation on first launch. |
| Low storage | < 1 GB free: warning pill. < 300 MB: capture disabled with explanation and a "Manage storage" shortcut. |
| Thermal state serious/critical | Preview drops to lower resolution and a simpler preview look; critical stops the session with a message (Apple-recommended). |
| Session interrupted (call, Siri, another app, multitasking) | Black viewfinder with "Camera unavailable" and the reason; auto-resume. |
| Runtime error / media services reset | Restart the session once automatically; show a retry button after a second failure. |
| App killed mid-capture or mid-develop | The RAW is already on disk; develop resumes on demand. Orphan temp files cleaned at launch. |
| Memory warning | Drop render caches; one full-res render at a time, always. |
| Corrupt or undecodable file | Show a placeholder with "Can't open this file", offer delete or share original. |
| Very large import (e.g. 100 MP DNG) | Develop with `scaleFactor` for previews; full-res export processed in tiles by Core Image; refuse files above a safety limit with a message. |
| Clock changes / time travel | Retention uses capture dates but never purges in the future. |
| Duo pose changes mid-timer | Timer continues; layout reflows; the session is not restarted. |
| Duo accessory not shown by the system | Subject preview silently unavailable; no error. |
| Locked-capture shots | Ingested at next app launch; shown with a "From Lock Screen" badge until viewed. |
| Region where shutter sound is forced | Mute toggle hidden. |

## 16. Visual design

- Background black (#000), chrome text white at 60–100%, one accent: **cream** (#F1E4C8) for selection, lock state and level.
- Type: SF Pro Text/Display; SF Mono (tabular) for numbers (EV, timer, counters). Small caps-like tracking for labels ("AE/AF LOCK").
- Icons: SF Symbols, regular weight, 22 pt.
- Motion: springs 0.35 s, no bounces on the viewfinder.
- App icon: abstract, our own (no film canister or brand references).
- Readability on bright scenes: chrome sits on black bars; overlays inside the viewfinder use a soft shadow and a blurred dark capsule.

## 17. Out of scope (v1)

Video, Live Photos, Portrait/depth, ProRAW pipeline, 48 MP Bayer RAW, full manual controls (ISO/shutter/WB/focus peaking), user LUT import, more looks, recipe sharing, accounts, cloud sync, product analytics, in-app purchases, ads, Android, Apple Watch, light leaks/date stamps.

## 18. Decisions from arul (29 Nov 2026)

1. **Price**: fully free. No trial, no unlock (replaces the trial + one-time unlock in the brief and MVP).
2. **Retention**: keep RAWs forever by default; Settings can switch to 30-day trash.
3. **Night**: a tappable Night chip in low light, like the iOS Camera's Night button; never automatic.
4. **Crash reporting**: Sentry is required.

Still open: App Store subtitle ("Three Looks from RAW" vs "A Simple RAW Camera"); look direction after review.
