# Look research (30 Nov 2026)

Web research behind the look rebuild. Ideas and published maths are fair game; code may only be copied from permissive licences (MIT/BSD/Apache). We do not copy Chromagraph's look or assets.

## Chromagraph / Steve Yedlin (principles only; no numbers are published)
- RAW, Apple processing skipped, one fixed "display prep" transform; per-shot changes limited to colour and luminance balance. The look is deliberately opinionated. Controls: colour, tone, exposure, grain (amount, size, "pixel-size grain"), halation. Sources: [Newsshooter](https://www.newsshooter.com/2026/10/28/chromagraph-camera-ios-app-by-steve-yedlin-asc/), [No Film School](https://nofilmschool.com/rian-johnson-steve-yedlin-app), [On Color Science](https://www.yedlin.net/NerdyFilmTechStuff/OnColorScience/).
- **Its viewfinder does not show the look**; photos "develop" after capture. Our live graded preview is a real advantage.
- Film saturation is subtractive: saturated colours get darker and shift, rather than wash out ([Two Kinds of Saturation](https://yedlin.net/NerdyFilmTechStuff/TwoKindsOfSatuartion.html)). → our `density`.
- Grain is probabilistic and re-seeded, never a scanned plate ([On Film Grain Emulation](https://yedlin.net/NerdyFilmTechStuff/OnFilmGrainEmulation.html)). Halation = reddish wrap at high-contrast edges.

## Open-source rendering numbers
| Source | Licence | Key numbers |
|---|---|---|
| Blender AgX via three.js | MIT (copyable) | Rec.2020 inset/outset matrices, log2 range −10…+6.5 EV; base curve contrast at grey ≈ 0.8 (flat), "Punchy" ≈ 1.08, sat 1.4 |
| darktable sigmoid | GPL-3 (ideas only) | contrast 1.5, "smooth": inset R/G/B 0.10/0.10/0.15, rotations +2°/−1°/−3° |
| darktable AgX | GPL-3 | contrast 3.0, toe 1.5, shoulder 3.3, preserve-hue 0.6 |
| OpenDRT v1.1 (Jed Smith) | GPL-3 | contrast 1.66 (≈1.28 at grey), toe 0.003, scene offset 0.005 (dehaze); presets Arriba 1.05, Aery 1.15 (D75), Colorful 1.5, Umbra 1.8 (D50); "brilliance" darkens saturated colours |
| agx-emulsion (spectral film) | GPL-3 code, CC BY-SA profiles | film system contrast ≈ 0.65 × 2.6 ≈ 1.56; per-channel Gaussian halation |

## Practical rules
- Good renders sit at ~1.2–1.35 contrast at mid-grey (d log display / d log scene); film print ~1.5. Ours: neutral ≈ 1.5, Cream ≈ 1.35, Punch ≈ 1.8 (by the sRGB-slope estimate).
- Haze = lifted floor + low mid contrast; a small scene-linear offset (0.003–0.015) before the curve removes it.
- Local contrast: radius ~1–1.5% of the image, amount 8–20%.
- Grain: apply last at output size; ~3 levels (8-bit) σ at mid-grey at viewing size; mostly mono.
- Halation: soft threshold in linear light, two Gaussians (r, 2.5r), orange near the edge, red further out.

## Lessons from arul's iPhone Duo RAWs (30 Nov)
Five Duo wide (26 mm f/1.6) daylight RAWs: backlit portraits in harsh sun, open-shade portraits, cloudy and hazy landscapes. Measured with `look-render patch` (OKLCh of 4% patches, Apple default vs each look) and `look-render trace` (one colour through each engine stage).
- **Cube resolution, not the look maths, broke skin in shade.** With a cube-root shaper a 65³ cube has only ≈ 2 cells per stop around skin/shadow levels, so a face in shade (C/L ≈ 0.03–0.08) sat about one cell from the neutral axis; trilinear interpolation leaked grey's grading (Night's cool shadow tint) into it and faces went purple. The shaper is now log-spaced (toe 0.01, ≈ 6 cells per stop above mid-shadow). A 128³ cube would still not be enough on its own.
- **Skin in shade is low-saturation and redder** (hue ≈ 35–45°, C/L ≈ 0.03) than the textbook skin patches; the skin window and saturation gate now cover it, and detection runs before the look's white balance.
- **A cool shadow tint is several times the chroma of shaded skin**, so even 20% of it reads as bruising: shadow tints skip skin and warm low-chroma colours entirely.
- **Apple's local tone mapping lifts faces against bright skies**; our global curves can't fully match it. Punch now opens its shadows; a local shadow lift is the next candidate for backlit portraits.

## Next candidates (not done yet)
0. Local shadow lift (guided-filter base layer) for backlit portraits, as Apple's render does.
1. Per-channel tone in AgX-style inset primaries (MIT matrices) for more natural highlight desaturation.
2. Scene-linear offset per look instead of only a display black point.
3. Two-Gaussian, red/orange halation.
4. Viewfinder: Apple Log preview format linearised with the published constants (BSD-3 colour-science), then the same LUT, for a closer preview/photo match (M3).
