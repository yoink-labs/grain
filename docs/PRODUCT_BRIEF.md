# Grain: product brief (from arul)

## What it is
Yoink Labs' answer to Chromagraph Camera: a RAW camera that develops photos with a beautiful film look of our own.

## Non-negotiables
1. **Pictures look great.** This is the #1 priority, above everything else.
2. **Premium, super clean, professional UI.** It should feel like a high-end camera, not a filter app.
3. **Looks great on normal iPhones AND on iPhone Duo.**
   - On iPhone Duo, use all of the screens the way Apple's Camera app does (outer display + the large inner display, including half-folded poses), plus some cool Duo-specific features.
   - Chromagraph just letterboxes its phone layout on the Duo. We must not.
4. **Default = point-and-shoot, pick a style.** That's what most people will do.
5. **For people who want more:** simple sliders (tone, color, texture/grain, etc.) and extra toggles. Never in the way of the default flow.

## Looks (our own; never copy Chromagraph's, never use trademarked film names like Portra, CineStill, Kodak, Fuji stock names)
- **Cream** (default, daylight): warm cream highlights, teal shadows and greens, slightly lifted blacks, muted saturation, gentle highlight roll-off, fine grain, protected/natural skin.
- **Punch**: richer daylight color for landscapes; deeper blues and reds, cleaner shadows.
- **Night**: clean low light; keeps shadow detail, mild noise reduction, lamps/practicals hold their color instead of blowing to white.

## Chromagraph weaknesses we must beat
- Crashes / instability
- Viewfinder does not match the final photo (we should preview the look live, or as close as possible)
- Soft, muddy files with no output sharpening (add proper output sharpening)
- Look is too yellow
- Poor low light (muddy, crushed shadows, blown lamps)
- Phone layout letterboxed on iPhone Duo
- No free trial on a $12.99 app

## Feature parity list
- 1x / 0.5x lenses (and tele where available), flash
- Aspect ratio, grid, level, mute shutter
- Timer 3s / 10s, burst 3 / 5
- Exposure compensation + AE/AF lock (tap / long-press)
- RAW gallery (filmstrip + grid) with non-destructive edits, undo, share, delete
- Export JPEG / HEIF with size and quality settings
- Auto-export to Photos
- Keep RAWs forever vs auto-trash after 30 days
- Import RAW from Photos / Files
- Lock Screen, Control Center and Action Button capture

## Business
- Free. No trial, no in-app purchase, no subscription, no ads (decided by arul, 29 Nov 2026; replaces the earlier trial + one-time unlock).
- Sentry crash and error reporting is required.
- No backend. Zero infra cost. Follow `.agents/skills/yoink-labs/SKILL.md`.

## Testing (arul isn't sure how; proposal)
- Download public RAW/DNG samples (iPhone DNGs especially) into a fixtures folder.
- Build a mock capture source so the app runs in the iOS Simulator (no camera there).
- Render the looks on the samples with a CLI/macOS harness or snapshot tests; save before/after images in `docs/look-tests/` for review.
- Real-device testing via TestFlight later.
