# RAW / DNG test fixtures

Public, redistributable RAW files for testing Grain's RAW decode, film-look
and grading pipeline. They are **not in git**. `Fixtures/raw/` is listed in the
root `.gitignore`, and only the manifest is tracked. Fetch them with:

```sh
scripts/fetch-fixtures.sh                 # all fixtures (~309 MiB)
scripts/fetch-fixtures.sh <filename> ...  # just the named ones
```

The script reads [`manifest.tsv`](manifest.tsv) (columns: `filename sha256
bytes url source license camera scene`) and downloads each file into
`Fixtures/raw/` with `curl -fL --retry 3`. It checks every download with
`shasum -a 256` and stops with an error if a hash does not match. Files that
are already present with the right hash are skipped, so you can run it as many
times as you like. A corrupted or truncated local file is downloaded again.
Downloads go to `<name>.part` first and are moved into place only after the
hash matches.

To add a fixture, append a row to `manifest.tsv` (tab-separated, lowercase
sha256, exact byte count, https URL), run the script, and add a row to the
table below. Only add files that have a clear license that allows
redistribution (CC0 preferred).

## Files

Raw type key:
- **Bayer DNG**: mosaiced CFA data (`PhotometricInterpretation` = CFA). This is what the AVFoundation Bayer RAW / third-party-app capture path produces.
- **Apple ProRAW**: Apple's demosaiced, linear DNG (`LinearRaw`, 3 samples per pixel), as written by the Camera app's ProRAW mode or via the ProRAW capture API.
- **Linear DNG (other)**: a non-Apple demosaiced linear DNG.

Resolution is the stored raw image size. If it differs, the DNG default crop is shown in parentheses.

### iPhone

| File | Camera | Raw type | Resolution | Scene | License | Source |
|---|---|---|---|---|---|---|
| `apple-iphone12pro-proraw-lake-sky.dng` | Apple iPhone 12 Pro (iOS 14.3), wide | Apple ProRAW: DNG 1.4, 12-bit LinearRaw, lossless JPEG | 4032×3024 | Daylight landscape. Lake with mirror reflections of a pine treeline, blue sky with cirrus/cumulus, dry grass and leaf litter in the foreground. ISO 32. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Apple/iPhone%2012%20Pro/) (id 4264) |
| `apple-iphone13promax-bayer-stage-overexposed.dng` | Apple iPhone 13 Pro Max (iOS 18.5), wide | Bayer DNG: DNG 1.3, 16-bit container, lossless JPEG | 4032×3024 | Harsh midday sun. Outdoor festival stage with a band, a few people, white sky and bright pavement. Deliberately overexposed by the photographer, so it is a good highlight-recovery test. ISO 50. | CC BY-SA 4.0. Attribution: "Tim" on discuss.pixls.us | [discuss.pixls.us PlayRaw](https://discuss.pixls.us/t/my-sons-band-playing-on-a-hot-summer-morning/51031) |
| `apple-iphone15pro-proraw-jxl-window-stilllife.dng` | Apple iPhone 15 Pro (iOS 17.5.1), wide 48 MP | Apple ProRAW: DNG 1.7, 16-bit LinearRaw, **JPEG XL** compressed, no opcode lists | 8064×6048 | Window-lit interior still life. Water bottle, rubber ring, lens cap, glass vial, yellow wall, floral tablecloth with a hard patch of sunlight. ISO 100. | CC0 1.0 | [RawDB](https://rawdb.dnglab.org/sets/Apple/iPhone%2015%20Pro) |
| `apple-iphone16promax-proraw-tele-eagle-sky.dng` | Apple iPhone 16 Pro Max (iOS 18.3.1), **telephoto** | Apple ProRAW (captured with ProCamera): DNG 1.6, 10-bit LinearRaw, lossless JPEG | 4032×3024 | Daylight telephoto. Bald eagle on a dead branch against a blue sky, with white head/tail and near-black body feathers. ISO 50. | CC0 1.0 | [RawDB](https://rawdb.dnglab.org/sets/Apple/iPhone%2016%20Pro%20Max) |
| `apple-iphonexs-bayer-facade-ivy-dusk.dng` | Apple iPhone XS (ProCamera 12.4) | Bayer DNG: DNG 1.4, lossless JPEG | 4032×3024 | Dusk. Office facade whose windows reflect a sunset sky and masts, with a dense ivy hedge (foliage) in shade below. ISO 25. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Apple/iPhone%20XS/) (id 3372) |
| `apple-iphone8-bayer-colorchecker-gray.dng` | Apple iPhone 8 (iOS 11.3.1) | Bayer DNG: DNG 1.4, lossless JPEG | 4032×3024 | Neutral/colour reference. Part of an X-Rite ColorChecker Classic (including the gray row) and yellow paint chips on a gray speckled tabletop, indoor light. ISO 20. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Apple/iPhone%208/) (id 2835) |
| `apple-iphone7plus-bayer-aerial-landscape.dng` | Apple iPhone 7 Plus (ProCamera 10.2) | Bayer DNG: DNG 1.4, lossless JPEG | 4032×3024 | Daylight aerial landscape. Green fields, dark forest, cloud shadows, cumulus band and hazy blue sky. ISO 20. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Apple/iPhone%207%20Plus/) (id 939) |
| `apple-iphonese-bayer-dim-interior.dng` | Apple iPhone SE, 1st gen (VSCO) | Bayer DNG: DNG 1.4, lossless JPEG | 4032×3024 | Dim indoor, mixed artificial light. Old cream netbook on a black printer, beige wall, tiles. ISO 160, 1/33 s. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Apple/iPhone%20SE/) (id 1207) |
| `apple-iphone6splus-bayer-backlit-street.dng` | Apple iPhone 6s Plus (Camera+ 9.0.1) | Bayer DNG: DNG 1.4, lossless JPEG | 4032×3024 | High-DR backlit city. Sun in frame breaking through clouds, apartment blocks and a street in deep shadow, flare. ISO 25. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Apple/iPhone%206s%20Plus/) (id 915) |

### Other DNGs (variety)

| File | Camera | Raw type | Resolution | Scene | License | Source |
|---|---|---|---|---|---|---|
| `leica-m9-8bit-tungsten-interior.dng` | Leica M9 | Bayer DNG (camera-native): DNG 1.0, **8-bit** "compressed" mode (uncompressed tiles plus a linearization table) | 5216×3472 (5212×3468) | Lamp-lit interior. Tungsten wall lamp blowing out the corner, framed print, dark leather chair, glass door. ISO 640. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Leica/M9/) (id 753) |
| `canon-eos70d-adobedng-night-street-portrait.dng` | Canon EOS 70D, converted to DNG (Adobe DNG Converter) | Bayer DNG (converted): DNG 1.4, lossless JPEG | 5568×3708 (5472×3648) | Night street with skin tones. Woman in a pink coat waving in the foreground, crowd, floodlit St Basil's Cathedral, mixed sodium/LED street light. ISO 3200. | CC BY-SA 4.0. Attribution: discuss.pixls.us user "anon43125638" (account since anonymised) | [discuss.pixls.us PlayRaw](https://discuss.pixls.us/t/new-year-on-red-square-moscow-2020/30909) |
| `ricoh-griiix-night-street-office.dng` | Ricoh GR IIIx | Bayer DNG (camera-native): DNG 1.2, 14-bit, lossless JPEG | 6112×4064 (6000×4000) | Night street. London office lobby seen through glass, with lit escalators, a large colourful artwork, dark pavement and bollards. ISO 1250. | CC BY-SA 4.0. Attribution: "platypus" on discuss.pixls.us | [discuss.pixls.us PlayRaw](https://discuss.pixls.us/t/office-building-at-night-london/43642) |
| `samsung-s23plus-linear-candle-lowlight.dng` | Samsung Galaxy S23+ | Linear DNG (other): DNG 1.6, 14-bit LinearRaw, lossless JPEG | 8160×6120 | Extreme low light. A single candle flame in darkness, with a warm glow on the wax. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Samsung/Galaxy%20S23%2B/) (id 7150) |
| `google-pixel4a-bayer-forest-foliage.dng` | Google Pixel 4a (HDR+) | Bayer DNG: DNG 1.4, lossless JPEG | 4032×3024 (4016×3008) | Forest floor and foliage. Tree trunk ringed by a mushroom cluster, moss, ivy and autumn leaves, with a bright sky through bare trees. ISO 55. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Google/Pixel%204a/) (id 4176) |
| `honor-hrylx1-bayer-sunset-silhouette.dng` | Huawei/Honor HRY-LX1 (Honor 10 Lite) | Bayer DNG: DNG 1.4, uncompressed | 4160×3120 (4144×3104) | High-DR sky. Sun setting behind silhouetted trees, gradient blue sky with clouds, a flooded field reflecting the sky. ISO 50. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/HUAWEI/HRY-LX1/) (id 3108) |
| `leica-q116-bayer-canal-foliage.dng` | Leica Q (Typ 116) | Bayer DNG (camera-native): DNG 1.4, 14-bit, uncompressed | 6120×4016 (6000×4000) | Foliage/greens. Blue rowing boat on a duckweed-covered canal between dense willows, soft overcast light. ISO 100. | CC0 1.0 | [raw.pixls.us](https://raw.pixls.us/data/Leica/Q%20%28Typ%20116%29/) (id 1797) |

Total: 16 files, 323,622,350 bytes (about 309 MiB). 9 are iPhone: 3 ProRAW
(12 Pro, 15 Pro with JPEG XL, 16 Pro Max telephoto) and 6 Bayer.

## Scene coverage

| Need | Fixtures |
|---|---|
| Daylight landscape | iphone12pro lake, iphone7plus aerial |
| Foliage / greens | leica-q116 canal, pixel4a forest, iphonexs ivy |
| Skin / people | eos70d night portrait (main face), iphone13promax stage (small figures, harsh sun) |
| High-dynamic-range sky | honor sunset, iphone6splus sun in frame, iphone12pro sky, iphonexs dusk reflections |
| Night / low-light street | eos70d Red Square, ricoh-griiix London |
| Lamp-lit interior | leica-m9 tungsten, iphonese dim interior, s23plus candle |
| Neutral / gray subject | iphone8 ColorChecker plus gray surface |
| Window light / hard light | iphone15pro still life |

Gap: none of these is a well-lit daylight portrait with skin filling the
frame. raw.pixls.us asks contributors not to submit people shots, and no
clearly licensed iPhone DNG portrait turned up.

## Licenses

- **CC0 1.0** (<https://creativecommons.org/publicdomain/zero/1.0/>): public
  domain dedication. No attribution required. Every raw.pixls.us file shows
  its license in the repository index, and these all show CC0. RawDB
  requires every sample set to be CC0 and lists `CC0 1.0` for each file.
- **CC BY-SA 4.0** (<https://creativecommons.org/licenses/by-sa/4.0/>): three
  discuss.pixls.us "PlayRaw" files, each released by its poster with the
  forum's standard notice "This file is licensed Creative Commons,
  By-Attribution, Share-Alike". If you redistribute them, credit the author
  as listed above and link the source topic. Any adapted image you publish
  (for example a rendered reference output committed to the repo or shipped
  in marketing) must also be CC BY-SA 4.0. Keep those three out of anything
  that cannot meet these terms, or use only the CC0 files there.

Files are byte-for-byte as served by the sources (sha256-pinned in the
manifest). Some may contain the original EXIF, including GPS.
