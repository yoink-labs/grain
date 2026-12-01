import CoreGraphics
import CoreImage
import CoreText
import DevelopCore
import DevelopKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

// look-render: develop RAW files with the app's own pipeline.
//
//   look-render render  <in.dng> [--look cream] [--size 2048] [--format jpeg|heif] [--quality 0.9] [--out file]
//   look-render contact <dir|files…> [--out docs/look-tests] [--tile 640] [--crops]
//   look-render check   <dir|files…>
//
// Exit code is non-zero if any file fails or any check fails.

let developer = Developer.shared
let usage = """
usage:
  look-render render  <in.dng> [--look cream|punch|night|neutral] [--size N] [--format jpeg|heif] [--quality Q] [--out FILE]
  look-render contact <dir|files…> [--out DIR] [--tile N] [--crops]
  look-render check   <dir|files…>
  look-render compare <dir|files…> [--out DIR] [--tile N]   (each look: previous version vs latest, beside Apple's render)
  look-render patch   <in.dng> --at x,y[;x,y…]   (OKLCh of a 4% patch, Apple default vs each look; 0…1, top-left origin)
"""

struct Args {
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    init(_ argv: [String]) {
        var i = 0
        while i < argv.count {
            let a = argv[i]
            if a.hasPrefix("--") {
                let key = String(a.dropFirst(2))
                if i + 1 < argv.count, !argv[i + 1].hasPrefix("--"), !["crops", "variants"].contains(key) {
                    options[key] = argv[i + 1]; i += 2; continue
                }
                flags.insert(key)
            } else {
                positional.append(a)
            }
            i += 1
        }
    }
}

func rawFiles(_ paths: [String]) -> [URL] {
    let exts: Set<String> = ["dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "pef"]
    var out: [URL] = []
    for p in paths {
        let url = URL(fileURLWithPath: p)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
            let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            out += items.filter { exts.contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        } else {
            out.append(url)
        }
    }
    return out
}

func write(_ cg: CGImage, to url: URL, quality: Double = 0.85) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        throw DevelopError.renderFailed("destination \(url.path)")
    }
    CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw DevelopError.renderFailed("write \(url.path)") }
}

func recipe(_ look: LookID) -> EditRecipe { EditRecipe(look: look, grainSeed: 1234) }

// MARK: - Drawing

func drawText(_ text: String, in ctx: CGContext, at point: CGPoint, size: CGFloat, alpha: CGFloat = 1, mono: Bool = false) {
    let font = CTFontCreateWithName((mono ? "Menlo" : "Helvetica Neue") as CFString, size, nil)
    let color = CGColor(gray: 1, alpha: alpha)
    let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    ctx.textPosition = point
    CTLineDraw(line, ctx)
}

/// Lays out tiles in a grid with a caption under each and a header line.
func sheet(title: String, tiles: [(CGImage, String, String)], columns: Int) -> CGImage? {
    guard let first = tiles.first?.0 else { return nil }
    let tw = first.width, th = first.height
    let pad = 16, caption = 44, header = 44
    let rows = (tiles.count + columns - 1) / columns
    let w = columns * tw + (columns + 1) * pad
    let h = header + rows * (th + caption) + (rows + 1) * pad
    let space = CGColorSpace(name: CGColorSpace.displayP3)!
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(CGColor(gray: 0.06, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    drawText(title, in: ctx, at: CGPoint(x: pad, y: h - header + 12), size: 18, alpha: 0.9)
    for (i, (img, label, detail)) in tiles.enumerated() {
        let r = i / columns, c = i % columns
        let x = pad + c * (tw + pad)
        let yTop = h - header - pad - r * (th + caption + pad)
        let rect = CGRect(x: x, y: yTop - img.height, width: img.width, height: img.height)
        ctx.draw(img, in: rect)
        drawText(label, in: ctx, at: CGPoint(x: x, y: Int(rect.minY) - 20), size: 15, alpha: 0.95)
        drawText(detail, in: ctx, at: CGPoint(x: x, y: Int(rect.minY) - 37), size: 10.5, alpha: 0.55, mono: true)
    }
    return ctx.makeImage()
}

// MARK: - Commands

func render(_ args: Args) throws {
    guard let input = args.positional.first else { print(usage); exit(2) }
    let look = LookID(rawValue: args.options["look"] ?? "cream") ?? .cream
    let format = ExportFormat(rawValue: args.options["format"] ?? "jpeg") ?? .jpeg
    let settings = ExportSettings(format: format, quality: Double(args.options["quality"] ?? "") ?? 0.9,
                                  maxDimension: Int(args.options["size"] ?? ""))
    let src = URL(fileURLWithPath: input)
    let out = URL(fileURLWithPath: args.options["out"]
        ?? src.deletingPathExtension().lastPathComponent + "-\(look.rawValue).\(format.fileExtension)")
    let start = Date()
    let data = try developer.export(.rawFile(src), recipe: recipe(look), settings: settings)
    try data.write(to: out)
    print(String(format: "%@ → %@ (%.2fs, %d KB)", src.lastPathComponent, out.path, Date().timeIntervalSince(start), data.count / 1024))
}

struct FixtureResult {
    var name: String
    var info: SourceInfo
    var stats: [LookID: ImageStats]
    var seconds: Double
}

let sheetLooks: [LookID] = [.neutral, .cream, .punch, .night]

func contact(_ args: Args) throws {
    let files = rawFiles(args.positional)
    guard !files.isEmpty else { print(usage); exit(2) }
    let outDir = URL(fileURLWithPath: args.options["out"] ?? "docs/look-tests")
    let tile = Int(args.options["tile"] ?? "") ?? 640
    var results: [FixtureResult] = []
    var failures = 0

    for file in files {
        let name = file.deletingPathExtension().lastPathComponent
        do {
            let start = Date()
            var tiles: [(CGImage, String, String)] = []
            var stats: [LookID: ImageStats] = [:]
            var info: SourceInfo?
            for look in sheetLooks {
                var opts = DevelopOptions.screen(tile)
                opts.cubeSize = 65
                let (img, i) = try developer.develop(.rawFile(file), recipe: recipe(look), options: opts)
                info = i
                let s = try developer.stats(img)
                stats[look] = s
                let label = look == .neutral ? "Our neutral develop" : look.displayName
                let detail = String(format: "clip %.1f%%  L %.2f  a %+.3f  b %+.3f", s.clippedFraction * 100, s.meanLab.x, s.meanLab.y, s.meanLab.z)
                tiles.append((try developer.cgImage(img), label, detail))
            }
            // Sheet: iPhone default (Apple's processing) as the benchmark, then our three looks.
            // The neutral develop is still computed above for stats and checks.
            if let apple = try? developer.appleDefault(.rawFile(file), maxDimension: tile) {
                let a = try developer.stats(apple)
                tiles[0] = (try developer.cgImage(apple), "iPhone default (Apple processing)",
                            String(format: "clip %.1f%%  L %.2f  a %+.3f  b %+.3f   (benchmark)", a.clippedFraction * 100, a.meanLab.x, a.meanLab.y, a.meanLab.z))
            }
            let title = "\(name)   ·   \(info?.cameraModel ?? "?")   ISO \(info?.iso.map { String(Int($0)) } ?? "?")   decoder \(info?.decoderVersion ?? "?")"
            if let cg = sheet(title: title, tiles: tiles, columns: 2) {
                try write(cg, to: outDir.appendingPathComponent("\(name).jpg"), quality: 0.82)
            }
            if args.flags.contains("crops") {
                try crops(file, name: name, outDir: outDir)
            }
            let secs = Date().timeIntervalSince(start)
            results.append(FixtureResult(name: name, info: info!, stats: stats, seconds: secs))
            print(String(format: "✓ %@ (%.1fs)", name, secs))
        } catch {
            failures += 1
            print("✗ \(name): \(error)")
        }
    }
    try writeIndex(results, to: outDir)
    if failures > 0 { exit(1) }
}

/// Before/after sheets for a look update: Apple's render and our neutral develop on top, then
/// one row per look with its previous version (before) beside the latest (after).
func compare(_ args: Args) throws {
    let files = rawFiles(args.positional)
    guard !files.isEmpty else { print(usage); exit(2) }
    let outDir = URL(fileURLWithPath: args.options["out"] ?? "docs/look-tests/compare")
    let tile = Int(args.options["tile"] ?? "") ?? 640
    var opts = DevelopOptions.screen(tile)
    opts.cubeSize = 65
    for file in files {
        let name = file.deletingPathExtension().lastPathComponent
        var tiles: [(CGImage, String, String)] = []
        let (neutral, _) = try developer.develop(.rawFile(file), recipe: recipe(.neutral), options: opts)
        if let apple = try? developer.appleDefault(.rawFile(file), maxDimension: tile) {
            tiles.append((try developer.cgImage(apple), "iPhone default (Apple processing)", "benchmark"))
        } else {
            // Keeps the two-column grid aligned: before | after on every look row.
            tiles.append((try developer.cgImage(neutral), "Apple render unavailable", "our neutral"))
        }
        tiles.append((try developer.cgImage(neutral), "Our neutral develop", "no look"))
        for look in LookID.userFacing where LookRegistry.latest(look).version > 1 {
            let latest = LookRegistry.latest(look).version
            for version in [latest - 1, latest] {
                let r = EditRecipe(look: look, lookVersion: version, grainSeed: 1234)
                let (img, _) = try developer.develop(.rawFile(file), recipe: r, options: opts)
                let s = try developer.stats(img)
                let label = "\(look.displayName) · \(version == latest ? "after" : "before") (v\(version))"
                tiles.append((try developer.cgImage(img), label, String(format: "clip %.1f%%  L %.2f", s.clippedFraction * 100, s.meanLab.x)))
            }
        }
        if let cg = sheet(title: "\(name)   ·   before / after", tiles: tiles, columns: 2) {
            try write(cg, to: outDir.appendingPathComponent("\(name).jpg"), quality: 0.82)
        }
        print("✓ \(name)")
    }
}

/// How far a look's mean luma may sit from the neutral develop's (`check`).
func lumaTolerance(_ look: LookID, neutralLuma: Double) -> Double {
    let brightFrame = 0.7          // neutral mean luma above this: usually clipping
    let bright = neutralLuma > brightFrame
    switch look {
    case .night: return bright ? 0.15 : 0.12
    default: return bright ? 0.12 : 0.08
    }
}

/// 100% crops from the centre: neutral vs each look, to judge sharpening and grain.
func crops(_ file: URL, name: String, outDir: URL) throws {
    var tiles: [(CGImage, String, String)] = []
    for look in sheetLooks {
        let (img, _) = try developer.develop(.rawFile(file), recipe: recipe(look), options: .export)
        let e = img.extent
        let size = CGSize(width: 720, height: 540)
        let rect = CGRect(x: (e.midX - size.width / 2).rounded(), y: (e.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        let crop = img.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        tiles.append((try developer.cgImage(crop), look == .neutral ? "Before · neutral (100%)" : "\(look.displayName) (100%)", "output sharpening + grain at full size"))
    }
    if let cg = sheet(title: "\(name)   ·   100% centre crops", tiles: tiles, columns: 2) {
        try write(cg, to: outDir.appendingPathComponent("crops/\(name)-100.jpg"), quality: 0.8)
    }
}

func writeIndex(_ results: [FixtureResult], to dir: URL) throws {
    var md = """
    # Look tests

    Generated by `scripts/render-looks.sh` (`look-render contact`) from the fixtures in `Fixtures/raw/`
    (see `Fixtures/README.md` for sources and licences). Each sheet shows the neutral develop
    ("before") and Cream, Punch and Night ("after") at screen size; `crops/` has 100% centre crops
    showing output sharpening and grain.

    Renders of the CC BY-SA 4.0 fixtures (`apple-iphone13promax-…`, `canon-eos70d-…`, `ricoh-griiix-…`)
    are themselves CC BY-SA 4.0, with attribution as listed in `Fixtures/README.md`.

    Stats: clip = % of pixels with a channel ≥ 254/255; L/a/b = mean OKLab (a > 0 magenta, b > 0 yellow).

    | Fixture | Camera | ISO | Neutral clip | Cream clip | Cream Δb vs neutral | Punch clip | Night clip | Time (4 looks) |
    |---|---|---|---|---|---|---|---|---|

    """
    for r in results {
        func clip(_ l: LookID) -> String { String(format: "%.1f%%", (r.stats[l]?.clippedFraction ?? 0) * 100) }
        let db = (r.stats[.cream]?.meanLab.z ?? 0) - (r.stats[.neutral]?.meanLab.z ?? 0)
        md += "| [\(r.name)](\(r.name).jpg) | \(r.info.cameraModel ?? "?") | \(r.info.iso.map { String(Int($0)) } ?? "?") | \(clip(.neutral)) | \(clip(.cream)) | \(String(format: "%+.4f", db)) | \(clip(.punch)) | \(clip(.night)) | \(String(format: "%.1fs", r.seconds)) |\n"
    }
    try md.write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
}

/// Fixture regression checks (ARCHITECTURE §4.5). Thresholds are deliberately loose
/// whole-frame guards; precise colour checks live in DevelopCoreTests.
func check(_ args: Args) throws {
    let files = rawFiles(args.positional)
    guard !files.isEmpty else { print("no fixtures found (run scripts/fetch-fixtures.sh)"); exit(0) }
    var failed = 0
    for file in files {
        let name = file.deletingPathExtension().lastPathComponent
        do {
            var stats: [LookID: ImageStats] = [:]
            for look in sheetLooks {
                let (img, _) = try developer.develop(.rawFile(file), recipe: recipe(look), options: .screen(768))
                stats[look] = try developer.stats(img)
            }
            let n = stats[.neutral]!
            var problems: [String] = []
            // Base colour accuracy: our neutral develop must agree with Apple's own decode of the
            // same file (a forced newer decoder once tinted every render green; looks-vs-neutral
            // checks can't see a cast in the base itself).
            if let cast = try? neutralCast(file) {
                if abs(cast.a) > 0.012 || abs(cast.b) > 0.012 {
                    problems.append(String(format: "neutral greys differ from Apple's decode (Δa %+.3f Δb %+.3f)", cast.a, cast.b))
                }
            }
            for look in LookID.userFacing {
                let s = stats[look]!
                // Punch's vivid colours sit on the gamut edge by design; allow it a little more.
                if s.clippedFraction > n.clippedFraction + (look == .punch ? 0.015 : 0.005) {
                    problems.append(String(format: "%@ clips %.2f%% more than neutral", look.rawValue, (s.clippedFraction - n.clippedFraction) * 100))
                }
                // Looks may shade exposure a little, never by a lot. On very bright frames (the
                // neutral develop above 0.7 mean luma, usually clipping) every look's soft shoulder
                // deliberately holds highlights down, and Night's always does (lamps).
                if abs(s.meanLuma - n.meanLuma) > lumaTolerance(look, neutralLuma: n.meanLuma) {
                    problems.append(String(format: "%@ mean luma %.3f vs neutral %.3f", look.rawValue, s.meanLuma, n.meanLuma))
                }
                // Whole-frame cast: Cream is meant to be warm, Night cool; nothing may go green or
                // strongly yellow.
                let da = s.meanLab.y - n.meanLab.y, db = s.meanLab.z - n.meanLab.z
                let yellowCap = look == .cream ? 0.04 : 0.02
                if db > yellowCap { problems.append(String(format: "%@ too yellow (Δb %+.4f)", look.rawValue, db)) }
                if da < -0.012 { problems.append(String(format: "%@ green cast (Δa %+.4f)", look.rawValue, da)) }
            }
            if problems.isEmpty {
                print("✓ \(name)")
            } else {
                failed += 1
                print("✗ \(name)\n    " + problems.joined(separator: "\n    "))
            }
        } catch {
            failed += 1
            print("✗ \(name): \(error)")
        }
    }
    print(failed == 0 ? "all \(files.count) fixtures pass" : "\(failed) of \(files.count) fixtures failed")
    if failed > 0 { exit(1) }
}

/// Prints each look's response to a gray ramp and a few reference colours (OKLab), for tuning.
func probe() {
    let stops: [Double] = [-6, -4, -2, -1, 0, 1, 2, 3, 4.5]
    for def in LookRegistry.all {
        let e = LookEngine(def.parameters)
        print("\(def.key)")
        for s in stops {
            let out = e.apply(RGB(repeating: 0.18 * pow(2, s)))
            let lab = ColorMath.oklab(fromP3: out)
            let enc = ColorMath.encodeSRGB(ColorMath.luminance(out)) * 255
            print(String(format: "  %+5.1f EV  out %5.1f/255  L %.3f  a %+.4f  b %+.4f", s, enc, lab.x, lab.y, lab.z))
        }
    }
}

// MARK: - Main

let argv = Array(CommandLine.arguments.dropFirst())
guard let command = argv.first else { print(usage); exit(2) }
let args = Args(Array(argv.dropFirst()))
do {
    switch command {
    case "render": try render(args)
    case "contact": try contact(args)
    case "compare": try compare(args)
    case "check": try check(args)
    case "probe": probe()
    case "sample": try sample(args)
    case "patch": try patch(args)
    case "trace": trace(args)
    default: print(usage); exit(2)
    }
} catch {
    print("error: \(error)")
    exit(1)
}

/// Mean linear-P3 RGB of a small region at each pipeline stage, to trace colour errors.
///   look-render sample <file.dng> --x 0.15 --y 0.5
func sample(_ args: Args) throws {
    guard let path = args.positional.first else { exit(2) }
    let url = URL(fileURLWithPath: path)
    let fx = Double(args.options["x"] ?? "0.5") ?? 0.5, fy = Double(args.options["y"] ?? "0.5") ?? 0.5
    func mean(_ img: CIImage) -> [Float] {
        let e = img.extent
        let r = CGRect(x: e.minX + e.width * fx - e.width * 0.02, y: e.minY + e.height * (1 - fy) - e.height * 0.02,
                       width: e.width * 0.04, height: e.height * 0.04)
        let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)])
        var px = [Float](repeating: 0, count: 4)
        developer.context.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                 format: .RGBAf, colorSpace: Developer.workingSpace)
        return Array(px.prefix(3))
    }
    func show(_ label: String, _ v: [Float]) {
        let m = max(v[1], 1e-6)
        print(String(format: "%-28@ R %.4f G %.4f B %.4f   (R/G %.3f  B/G %.3f)", label as NSString, v[0], v[1], v[2], v[0] / m, v[2] / m))
    }
    show("apple default", mean(try developer.appleDefault(.rawFile(url), maxDimension: 1200)))
    let dec = RAWDecoder()
    var st = RAWDecoder.Settings(); st.scaleFactor = 0.3
    let (scene, info) = try dec.decode(.rawFile(url), settings: st)
    show("scene-linear decode", mean(scene))
    print("decoder", info.decoderVersion ?? "?")
    let f = try dec.makeFilter(.rawFile(url))
    print("neutralTemperature", f.neutralTemperature, "tint", f.neutralTint, "baselineExposure", f.baselineExposure)
    let variants: [(String, (CIRAWFilter) -> Void)] = [
        ("default", { _ in }),
        ("boost 0", { $0.boostAmount = 0 }),
        ("boostShadow 0", { $0.boostShadowAmount = 0 }),
        ("ltm 0", { $0.localToneMapAmount = 0 }),
        ("contrast 0", { $0.contrastAmount = 0 }),
        ("edr 0", { $0.extendedDynamicRangeAmount = 0 }),
        ("gamut off", { $0.isGamutMappingEnabled = false }),
        ("highlight rec on", { if #available(macOS 26.0, *) { $0.isHighlightRecoveryEnabled = true } }),
        ("lens corr on", { $0.isLensCorrectionEnabled = true }),
        ("nr 0.1", { $0.luminanceNoiseReductionAmount = 0.1 }),
        ("sharp 0.1", { $0.sharpnessAmount = 0.1 }),
        ("draft off", { $0.isDraftModeEnabled = false }),
        ("version newest", { $0.decoderVersion = $0.supportedDecoderVersions.last! }),
        ("version first", { $0.decoderVersion = $0.supportedDecoderVersions.first! }),
        ("all ours", { f in f.boostAmount = 0; f.boostShadowAmount = 0; f.localToneMapAmount = 0; f.contrastAmount = 0; f.extendedDynamicRangeAmount = 0; f.isGamutMappingEnabled = false }),
    ]
    for (name, apply) in variants {
        let g = try dec.makeFilter(.rawFile(url)); g.scaleFactor = 0.3
        apply(g)
        if let o = g.outputImage { show("variant " + name, mean(o)) }
    }
    let (neutral, _) = try developer.develop(.rawFile(url), recipe: EditRecipe(look: .neutral), options: .screen(1200))
    show("neutral develop", mean(neutral))
}

/// Runs one colour through every look engine (no Core Image): `--lab L,a,b` is a colour as our
/// neutral develop renders it (display-linear OKLab); it is inverted to scene-linear first.
func trace(_ args: Args) {
    let v = (args.options["lab"] ?? "0.32,0.016,0.018").split(separator: ",").compactMap { Double($0) }
    let lin = ColorMath.p3(fromOKLab: SIMD3(v[0], v[1], v[2]))
    let enc = RGB(ColorMath.encodeSRGB(lin.x), ColorMath.encodeSRGB(lin.y), ColorMath.encodeSRGB(lin.z))
    var scene = DisplayToScene.neutralInverse.sceneLinear(fromEncoded: enc)
    if let rgb = args.options["srgb"]?.split(separator: ",").compactMap({ Double($0) }), rgb.count == 3 {
        scene = ColorMath.p3Linear(fromEncodedSRGB: RGB(rgb[0], rgb[1], rgb[2]) / 255)   // as the regression tests feed skin
    }
    print(String(format: "scene %.4f %.4f %.4f  skin %.2f", scene.x, scene.y, scene.z, LookEngine.skinWeight(ColorMath.oklab(fromP3: scene))))
    for look in sheetLooks {
        let out = LookEngine(LookRegistry.latest(look).parameters).apply(scene)
        let lab = ColorMath.oklab(fromP3: out)
        let lch = ColorMath.lch(fromLab: lab)
        print(String(format: "  %-8@ L %.3f  C %.3f  h %5.1f", look.rawValue as NSString, lch.x, lch.y, lch.z))
    }
    if let name = args.options["look"], let id = LookID(rawValue: name) {
        let base = LookRegistry.latest(id).parameters
        var variants: [(String, LookParameters)] = []
        var p = base; p.color.split = .none; variants.append(("no split", p))
        p = base; p.whiteBalance = .init(mired: 0, tint: 0); variants.append(("no wb", p))
        p = base; p.color.bands = []; variants.append(("no bands", p))
        p = base; p.color.density = 0; variants.append(("no density", p))
        p = base; p.tone = LookRegistry.latest(.neutral).parameters.tone; variants.append(("neutral tone", p))
        p = base; p.color.saturation = 0; variants.append(("sat 0", p))
        for (label, params) in variants {
            let lch = ColorMath.lch(fromLab: ColorMath.oklab(fromP3: LookEngine(params).apply(scene)))
            print(String(format: "  %-14@ L %.3f  C %.3f  h %5.1f", label as NSString, lch.x, lch.y, lch.z))
        }
    }
}

/// Samples small patches (faces, skies) in Apple's render and each look, for tuning.
func patch(_ args: Args) throws {
    guard let path = args.positional.first, let at = args.options["at"] else { print(usage); exit(2) }
    let url = URL(fileURLWithPath: path)
    let points = at.split(separator: ";").compactMap { p -> (Double, Double)? in
        let v = p.split(separator: ",").compactMap { Double($0) }
        return v.count == 2 ? (v[0], v[1]) : nil
    }
    var renders: [(String, CIImage)] = [("apple", try developer.appleDefault(.rawFile(url), maxDimension: 1200))]
    for look in sheetLooks {
        renders.append((look.rawValue, try developer.develop(.rawFile(url), recipe: recipe(look), options: .screen(1200)).0))
    }
    if args.flags.contains("variants"), let v = args.options["look"].flatMap(LookID.init(rawValue:)) {
        var o = DevelopOptions.screen(1200); o.applyHalation = false; o.applyGrain = false; o.applySharpening = false
        renders.append(("\(v.rawValue)-nofx", try developer.develop(.rawFile(url), recipe: recipe(v), options: o).0))
        var r = recipe(v); r.noiseReduction = .low
        renders.append(("\(v.rawValue)-nrlow", try developer.develop(.rawFile(url), recipe: r, options: .screen(1200)).0))
        var c = DevelopOptions.screen(1200); c.cubeSize = 128
        renders.append(("\(v.rawValue)-cube128", try developer.develop(.rawFile(url), recipe: recipe(v), options: c).0))
    }
    for (x, y) in points {
        print(String(format: "patch %.2f,%.2f", x, y))
        for (name, img) in renders {
            let e = img.extent
            let r = CGRect(x: e.minX + e.width * (x - 0.02), y: e.minY + e.height * (1 - y - 0.02), width: e.width * 0.04, height: e.height * 0.04)
            let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)])
            var px = [Float](repeating: 0, count: 4)
            developer.context.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                     format: .RGBAf, colorSpace: Developer.workingSpace)
            let lab = ColorMath.oklab(fromP3: RGB(Double(px[0]), Double(px[1]), Double(px[2])))
            let c = (lab.y * lab.y + lab.z * lab.z).squareRoot()
            var h = atan2(lab.z, lab.y) * 180 / .pi; if h < 0 { h += 360 }
            print(String(format: "  %-8@ L %.3f  C %.3f  h %5.1f   (a %+.3f b %+.3f)", name as NSString, lab.x, c, h, lab.y, lab.z))
        }
    }
}

/// Mean OKLab (a, b) difference between our neutral develop and Apple's decode, measured only
/// on pixels Apple renders as near-neutral (greys, whites): a colour cast shows there, while
/// saturation differences in colourful areas don't count.
func neutralCast(_ file: URL) throws -> (a: Double, b: Double) {
    let w = 96
    let (ours, _) = try developer.develop(.rawFile(file), recipe: recipe(.neutral), options: .screen(w))
    let apple = try developer.appleDefault(.rawFile(file), maxDimension: w)
    func pixels(_ img: CIImage) -> ([Float], Int, Int) {
        let r = img.extent.integral
        var px = [Float](repeating: 0, count: Int(r.width) * Int(r.height) * 4)
        developer.context.render(img, toBitmap: &px, rowBytes: Int(r.width) * 16, bounds: r, format: .RGBAf, colorSpace: Developer.workingSpace)
        return (px, Int(r.width), Int(r.height))
    }
    let (po, wo, ho) = pixels(ours), (pa, wa, ha) = pixels(apple)
    let wm = min(wo, wa), hm = min(ho, ha)
    var sa = 0.0, sb = 0.0, count = 0.0
    for y in 0..<hm {
        for x in 0..<wm {
            let io = (y * wo + x) * 4, ia = (y * wa + x) * 4
            let la = ColorMath.oklab(fromP3: RGB(Double(pa[ia]), Double(pa[ia + 1]), Double(pa[ia + 2])))
            let lo = ColorMath.oklab(fromP3: RGB(Double(po[io]), Double(po[io + 1]), Double(po[io + 2])))
            let ca = (la.y * la.y + la.z * la.z).squareRoot()
            guard ca < 0.03, (0.3...0.92).contains(la.x), (0.3...0.92).contains(lo.x) else { continue }
            sa += lo.y - la.y; sb += lo.z - la.z; count += 1
        }
    }
    guard count > 20 else { return (0, 0) }   // no neutral areas to judge
    return (sa / count, sb / count)
}
