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
                if i + 1 < argv.count, !argv[i + 1].hasPrefix("--"), !["crops"].contains(key) {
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
                let label = look == .neutral ? "Before · neutral develop" : look.displayName
                let detail = String(format: "clip %.1f%%  L %.2f  a %+.3f  b %+.3f", s.clippedFraction * 100, s.meanLab.x, s.meanLab.y, s.meanLab.z)
                tiles.append((try developer.cgImage(img), label, detail))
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
            for look in LookID.userFacing {
                let s = stats[look]!
                if s.clippedFraction > n.clippedFraction + 0.005 {
                    problems.append(String(format: "%@ clips %.2f%% more than neutral", look.rawValue, (s.clippedFraction - n.clippedFraction) * 100))
                }
                // Looks may shade exposure a little, never by a lot. Night is allowed more on bright
                // frames: its strong shoulder deliberately holds highlights (lamps) down.
                let lumaTolerance = look == .night ? 0.12 : 0.08
                if abs(s.meanLuma - n.meanLuma) > lumaTolerance {
                    problems.append(String(format: "%@ mean luma %.3f vs neutral %.3f", look.rawValue, s.meanLuma, n.meanLuma))
                }
                // Whole-frame cast: Cream may warm slightly (b up), nothing may go green or strongly yellow.
                let da = s.meanLab.y - n.meanLab.y, db = s.meanLab.z - n.meanLab.z
                if db > 0.02 { problems.append(String(format: "%@ too yellow (Δb %+.4f)", look.rawValue, db)) }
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
    case "check": try check(args)
    case "probe": probe()
    default: print(usage); exit(2)
    }
} catch {
    print("error: \(error)")
    exit(1)
}
