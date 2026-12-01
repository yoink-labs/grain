# Grain — v1 MVP

A Yoink Labs iPhone camera. Stills only. Free (no trial, no purchase), three of our own looks, no backend.

Checked against the US App Store on 29 Nov 2026 (America/New_York). This is not trademark clearance.

## Name

The product name is **Grain**. Keep the home-screen name that short, like Flashback and Wanderer.

The name is crowded. Do not list the app as “Grain Cam”, “Grain Camera”, “Grain — Film Camera”, or “Grain - Pro Film Camera”. Those are already taken:

| App | Developer | Category | Price | Ratings | Notes |
|---|---|---|---|---|---|
| [Grain Cam](https://apps.apple.com/us/app/grain-cam/id1135771468) | Yang Yin (`RoboChow.GrainCam`) | Photo & Video | Free | 244, 3.0 | 90s timestamp / grain-filter cam. Released 16 Sep 2016, last update 24 Nov 2019. Site: graincam.com. |
| [Grain - Pro Film Camera](https://apps.apple.com/us/app/grain-pro-film-camera/id6828590858) | Nikunj Jaipal Singh (`com.graincamera.ios`) | Photo & Video | Free, no IAP | 1, 5.0 | Direct competitor. Unprocessed RAW, skips Apple processing, film looks, grain/halation, live preview, DNG, night burst-merge, video. Released 6 Nov 2026. Site: https://grainprocamera.netlify.app/. Android app (com.graincamera) also exists. |
| [Grain — Film Camera](https://apps.apple.com/us/app/grain-film-camera/id6809442033) | Mikhail Zhadko (`zhadko.Grain`) | Photo & Video | Free + “Grain Pro” subscription (7-day trial) | 0 | 147 film stocks, live viewfinder, rolls, import, Action Button. Released 22 Nov 2026. Requires iOS 26.2. |
| [GrainLab Film Grain Editor](https://apps.apple.com/us/app/grainlab-film-grain-editor/id6630375395) | Marvin Krueger | Graphics & Design | Free | 216, 4.9 | Grain overlay editor, not a camera. |
| film & grain | Henrik Helmers | Photo & Video | Free | 0 | Adjacent name only. |

Also nearby: WILD SHOT - Photo Filter Grain (126 ratings). Commodity grain-filter cameras (Dazz Cam, Huji, 1998 Cam) will show up in related search.

**Recommended listing:** app title **Grain**, subtitle **Three Looks from RAW** (or **A Simple RAW Camera**). Under 30 characters for the subtitle. Never use “Film Camera”, “Pro Film”, or “Cam” in the title.

Apple already approved two “Grain … Film Camera” apps in November 2026, so a short “Grain” plus a distinct subtitle may pass review. Search confusion is still likely, and a similarity rejection is possible. Bundle ID should not be `com.graincamera.*`.

Outside the store: [grain.com](https://grain.com) is Grain, the AI meeting-notetaker (registered 1997). Not a camera, but a well-known brand. grain.app is listed for sale at GoDaddy. grain.camera resolves (taken; HTTPS returned an empty page when checked). graincam.com is the 2016 Grain Cam site. getgrain.app is an unrelated tasks app. trygrain.app is an unrelated “Speak. Done.” app. DNS NXDOMAIN (possibly available, not a guarantee, do not buy yet): graincam.app, graincamera.app, withgrain.app, heygrain.app, grainlabs.app, usgrain.app. A Yoink path such as yoinklabs.dev/grain is fine for v1.

## Positioning

Chromagraph (Steve Yedlin / Rian Johnson, $12.99, no trial) is the reference: a point-and-shoot RAW camera that skips Apple’s look processing and develops one opinionated cinematic image. Grain is not a Knives Out / Yedlin clone. We ship our own three looks and a simpler, more reliable app.

Where we should beat Chromagraph:

- Free: no trial, no unlock (arul, 29 Nov 2026).
- Stability. Chromagraph has been leaking ratings to crashes and Duo bugs.
- A viewfinder that is close to the final look (Chromagraph is “shoot first, see it after,” and exposure often misses).
- Output sharpening and a dedicated Night look, because Chromagraph’s default crushes and muddies low light, and reviewers say unsharpened RAW looks soft.
- A real iPhone Duo and iPad layout. Chromagraph letterboxes on Duo; Grain should use the wide display, with reachable controls, not a 9:16 column in the middle.
- Three looks instead of one, including Night.
- Optional RAW retention policy so files do not fill the phone with no warning.

We are not trying to be Halide (full manual), No Fusion (recipe shop), or the two existing “Grain Film Camera” apps (many stocks, LUTs, video, subscriptions). v1 is stills, three looks, point-and-shoot.

## Looks

Implement ourselves from scene-linear RAW (tone, color, texture). Do not ship LUTs or names from Kodak, Fuji, CineStill, Yedlin, or Chromagraph. Do not drop CC BY-SA HaldCLUTs or GPL Filmulator code into the binary. Cream is in the family of the Duo samples (warm cream highlights, teal-leaning shadows and greens, milky blacks, muted sat, soft rolloff, fine grain, good skin) but is our own grade. Parameters below are starting targets; tune on real iPhone RAW.

> Superseded for the shipped looks by SPEC §7 (v2, Dec 2026): all three are now muted and cinematic (Punch gets its drama from contrast and density, not saturation). The targets below are the v1 starting point.

### Cream (default daylight)

For people, skies, and everyday color.

- White balance: a little warm of neutral daylight, about +200 to +400 K; tint near 0 or a touch magenta, not green.
- Curve: black point lifted to about 8–15/255 (milky, not foggy). Soft S in the midtones. Highlight shoulder from about 80–85% input, output peaking near 240–248/255 so clouds roll off.
- Contrast: slightly softer than a linear RAW render.
- Split tone: shadows hue ~185–200 (teal), sat ~6–12; highlights hue ~38–50 (cream), sat ~8–15; balance toward highlights so skies go cream, not yellow-green.
- Color: greens a little toward teal (not yellow); blues muted ~10–25%; protect orange/skin and lift orange luminance slightly; overall sat about −5 to −15, or vibrance-style so skin holds.
- Grain: fine and light (Lightroom-equivalent amount ~15–25, size ~20–30).
- Halation: subtle, warm, tight, speculars only.
- Sharpening: mild output sharpen on every export.
- Do not force Cream in the dark; that is what Night is for.

### Punch (colorful daylight)

For landscapes and strong color when Cream feels quiet.

- White balance: ~5200–5500 K, slight negative tint (~−5), not warmer than ~5600 K.
- Curve: smaller black lift (~5–10/255), a bit more S-contrast than Cream, cleaner shadows, still a gentle highlight rolloff (highlights in the −20 to −30 range in Lightroom-like units).
- Color: reds +15 to +25 sat; oranges slightly down so skin does not go sunburned; blues a little more sat and a little darker; greens only a touch richer than Cream.
- Grain: finer and less than Cream (amount ~15–20).
- Halation: very little, or off by default.
- Overall sat a little higher than Cream, still not phone-HDR punch.

### Night (clean low light)

Fixes crushed, muddy caves and indoor dark. Not a heavy tungsten/cyan style grade.

- White balance: nearer neutral, or slightly cool. On mixed night RAW, err cooler rather than warmer. A small tint toward green (−5 to −10) only if lamps go magenta.
- Keep night looking like night; do not lift the whole frame to daylight.
- Curve: small black lift (~5–10/255), less midtone contrast than Cream, stronger highlight rolloff (highlights −30 to −60) so lamps keep color.
- Optional quiet split: shadows hue ~200–215, sat ~4–8; highlight warmth on lamps hue ~40–50, sat ~6–12. Quieter than a typical 800T recipe.
- Saturation: restrained, not teal-orange.
- Grain: a bit more than Cream to mask digital RAW noise (amount ~25–35, still fairly fine). Expose a slider.
- Halation: warm, small radius, only on the brightest lights; optional.
- Mild luminance NR plus output sharpen on this look.
- Suggest Night when the scene is dark, or make it one tap from the camera.

All three looks share Tone, Color, and Texture sliders that stay inside the look (exposure, contrast, warmth, sat, crossover / highlight-vs-shadow color, grain amount, halation amount). A reset-to-look-default control is required.

## Feature list (v1)

### Camera

- Point-and-shoot stills. No video.
- Lenses: at least 1x and 0.5x (ultra-wide) when the device supports RAW on that camera. Hide or disable lenses that cannot capture RAW, and say why. Front camera, with optional mirror.
- Default lens preference.
- Flash (off / auto / on) where the device allows it with RAW.
- Aspect ratios: at least 4:3, 3:2, 1:1, 16:9. 9:16 must actually be vertical, not a sideways 16:9.
- Timer: 3s and 10s.
- Burst.
- Viewfinder grid (rule of thirds) and visual level, both optional.
- Mute shutter (obey the hardware silent switch; offer a software mute as well).
- Exposure compensation, plus AE/AF lock (tap to focus/expose, long-press to lock, visible lock state).
- Viewfinder preview close to the final look, including the selected look and exposure. It will not be a perfect 1:1 of the full RAW develop, but it must not systematically come out much brighter or darker than what you framed.
- Macro toggle if the device shows one.

### Gallery and develop

- In-app gallery of shots, full-quality RAW kept, look and edits applied live and non-destructively.
- Tone, Color, Texture adjustments per photo, without leaving the look.
- Switch looks after the shot.
- Crop, plus flip/flop / rotate.
- Import iPhone RAWs (and DNG) from the library into the same pipeline. Non-iPhone RAWs are out of scope if they fail; do not pretend they work.
- Export JPEG or HEIF, with size and quality settings. Optional auto-export of the finished file to the Photo Library after each shot.
- RAW retention: keep forever, or move into a 30-day trash automatically, user-selectable, with a clear storage warning. Trashed RAWs are recoverable until the 30 days are up. Auto-exported JPEG/HEIF in Photos is not deleted when a RAW is trashed.
- Share from the gallery.

### System

- Lock Screen capture (Locked Camera Capture, iOS 18+), Control Center control, and Action Button / Camera Control App Intent, all opening Grain’s camera, not Apple Camera, on supported devices.
- iPhone, iPhone Duo, and iPad. Duo and iPad get a real wide layout: viewfinder uses the screen, controls in reach (not a tiny back button in the far corner), no unused letterbox. UI text must stay readable on light and dark scenes.
- English first. Data Not Collected. No account. No ads. No network requirement to shoot or export.

### Quality bar

- Must not crash on first launch, camera permission, AE/AF lock, or Duo.
- Output sharpening on every finished file.
- Night look plus NR so dark scenes are not Cream’s muddy leftover.
- If a camera or mode is unavailable (no RAW on that lens, older phone), explain it in the UI.

## Pricing

> **Superseded (29 Nov 2026):** arul decided Grain is fully free: no trial, no unlock. See SPEC §12. The text below is kept as research history.

Chromagraph is $12.99 paid-upfront with no trial, which is the main objection in reviews. Grain should be a **free download** with a **7-day full trial**, then a **non-consumable IAP** to unlock, **$8.99** (Family Sharing on).

That undercuts Chromagraph, avoids a subscription (unlike “Grain — Film Camera” / Grain Pro), and lets people try it. Implement the trial in-app with StoreKit 2 (`Product.SubscriptionInfo` is the wrong tool here). Record trial start in a way that survives reinstall reasonably well (App Account Token / iCloud keychain if signed in, plus a local stamp). After the trial, the camera can still open, but capture, export, and look changes require the unlock. Restore Purchases is required.

Do not ship as a paid app with no trial. That is Chromagraph’s problem.

## Out of scope for v1

- Video, Apple Watch, Android.
- 48MP Bayer RAW, Night mode multi-frame fusion, Portrait, Live Photos, ProRAW-as-the-pipeline (ProRAW still carries Apple fusion).
- Full manual dials (ISO, shutter, WB, focus peaking) like Halide. Exposure comp + AE/AF lock is enough.
- User LUT import, 14–147 film stocks, trademarked stock names, recipe sharing.
- Third-party camera RAW (Sony, Canon, etc.).
- Accounts, cloud sync, backend, analytics SDKs, push, ads.
- Multiple user-saved looks beyond the three, or condition packs.
- Depth / diffusion / light leaks / date stamps as a gimmick.

## Tech approach

- **Swift and SwiftUI**, iOS 17+ to match the RAW-capable range we care about. Use newer capture APIs (Locked Camera Capture, Control Center, Camera Control) where the OS has them, and degrade gracefully.
- **AVFoundation** single-frame **Bayer RAW / DNG** via `AVCapturePhotoOutput` (Apple computational photography off: not Deep Fusion / Smart HDR, not ProRAW fusion). Document the known limits: no 48MP Bayer RAW, no Night mode path, some lenses on older phones have no RAW.
- **Core Image + Metal** develop: demosaic / RAW decode, scene-linear color, look (curve, split tone, sat), grain, halation, NR, output sharpen, then JPEG/HEIF encode. Preview uses a faster/lower-res version of the same pipeline so the finder stays close to the file.
- **PhotoKit** for library import, auto-export, and optional save of DNG. App-owned RAW store (app container or a clearly managed PhotoKit space) so “keep forever vs 30-day trash” is ours to enforce.
- No StoreKit: Grain is free (no unlock, no trial). No receipts server.
- **No backend.** Zero infra cost. Privacy: Data Not Collected.
- Bundle ID under Yoink, for example `dev.yoinklabs.grain`, not `com.graincamera.*`.

## Milestones

1. **Skeleton.** New iOS app, camera permission, black viewfinder, shutter button, device list. Target a physical iPhone and an iPhone Duo; do not wait for Duo to start, but do not leave layout until the end.
2. **Capture.** 1x / 0.5x / front, Bayer RAW to DNG on disk, graceful “this lens has no RAW” state. Confirm files are unprocessed (not ProRAW fusion).
3. **Develop.** Metal/CI pipeline, Cream / Punch / Night, sharpening and NR, export JPEG/HEIF. Tune Cream against the Duo daylight samples; tune Night against cave / indoor dark.
4. **Preview.** Look-aware viewfinder and exposure that matches the file closely enough that a locked AE shot does not surprise you.
5. **Gallery.** Non-destructive Tone / Color / Texture, switch looks, crop, import iPhone RAW, auto-export, keep-forever vs 30-day trash.
6. **Camera chrome.** Flash, aspect ratios (including a correct 9:16), timer 3/10, burst, grid, level, mute, exposure comp, AE/AF lock, macro, default lens, mirrored front camera.
7. **Big screens.** Duo and iPad layouts that use the width, reachable controls, readable UI on light photos.
8. **System hooks.** Lock Screen, Control Center, Action Button / Camera Control.
9. **Ship.** Empty states, crash fixes, TestFlight on a Duo and at least one older RAW phone (for example iPhone 13 / 14). No App Store submission until asked.

## Open questions

- Final subtitle copy: “Three Looks from RAW” vs “A Simple RAW Camera”.
- Whether Night should auto-suggest in low light or stay manual-only in v1.
- Whether default RAW retention is “keep forever” or “30-day trash” (lean keep-forever, with a storage prompt after a large library).
