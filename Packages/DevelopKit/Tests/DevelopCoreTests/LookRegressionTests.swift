import Foundation
import Testing
import simd
@testable import DevelopCore

/// Numeric guard rails for every look. These run in milliseconds and catch the
/// classic failure modes: green/magenta casts, yellow whites, skin shifts, hard-clipped
/// highlights and broken tone curves. They guard *intent*, not neutrality: looks are
/// meant to be bold (Cream is warm, Night is cool), so tints are allowed within limits.
/// Absolute colour accuracy of the base develop is checked against Apple's own decode
/// in `look-render check` (a bug there once tinted every render green).
@Suite("Look regression")
struct LookRegressionTests {
    static let looks = LookRegistry.all

    func engine(_ def: LookDefinition) -> LookEngine { LookEngine(def.parameters) }
    func lab(_ c: RGB) -> SIMD3<Double> { ColorMath.oklab(fromP3: c) }
    func lch(_ c: RGB) -> SIMD3<Double> { ColorMath.lch(fromLab: lab(c)) }

    /// Skin reflectances (encoded sRGB): ColorChecker dark/light skin plus Monk-scale tones 2–9.
    /// Treated as scene reflectances lit so an 18% card lands at 0.18, i.e. a normally exposed portrait.
    static let skinTones: [RGB] = [
        RGB(115, 82, 68), RGB(194, 150, 130),
        RGB(243, 231, 219), RGB(247, 234, 208), RGB(234, 218, 186), RGB(215, 189, 150),
        RGB(160, 126, 86), RGB(130, 92, 67), RGB(96, 65, 52), RGB(58, 49, 42),
    ].map { $0 / 255 }

    @Test("Mid-gray stays neutral", arguments: looks)
    func midGrayNeutral(_ def: LookDefinition) {
        let out = lch(engine(def).apply(RGB(repeating: 0.18)))
        // The neutral baseline stays neutral; looks may tint gray a little, warm or cool.
        let limit = def.id == .neutral ? 0.006 : 0.03
        #expect(out.y < limit, "\(def.key) mid-gray chroma \(out.y)")
        // Any cast must be warm (cream) or cool (blue/teal), never green or magenta.
        if out.y > 0.004 {
            #expect((30...120).contains(out.z) || (180...260).contains(out.z), "\(def.key) mid-gray hue \(out.z)")
        }
    }

    @Test("Highlights are cream at most, never yellow", arguments: looks)
    func whitesNotYellow(_ def: LookDefinition) {
        for level in [0.9, 2.0, 6.0] {
            // Cream's whites are visibly cream; nothing may reach "yellow" (Chromagraph's
            // most common complaint). OKLab b ≈ 0.035 is about where cream turns yellow.
            let cap = def.id == .cream ? 0.035 : 0.02
            let out = lch(engine(def).apply(RGB(repeating: level)))
            #expect(out.y < cap + 0.005, "\(def.key) white \(level) chroma \(out.y)")
            let b = lab(engine(def).apply(RGB(repeating: level))).z
            #expect(b < cap, "\(def.key) white \(level) yellowness b=\(b)")
        }
    }

    @Test("Skin hue shift is small", arguments: looks)
    func skinProtected(_ def: LookDefinition) {
        let neutral = LookEngine(LookRegistry.latest(.neutral).parameters)
        let look = engine(def)
        for tone in Self.skinTones {
            let scene = ColorMath.p3Linear(fromEncodedSRGB: tone)
            let a = lch(neutral.apply(scene)), b = lch(look.apply(scene))
            let shift = abs(ColorMath.hueDelta(b.z, a.z))
            // Compare saturation (C/L) rather than raw chroma so a darker or brighter
            // tone curve doesn't count as a skin colour change.
            // Very pale skin has almost no chroma: judge it by absolute change instead.
            let satA = a.y / max(a.x, 1e-6), satB = b.y / max(b.x, 1e-6)
            // Skin keeps its hue; saturation may follow the look's character a little.
            if a.y > 0.04 {
                #expect(shift < 6, "\(def.key) skin \(tone) hue shift \(shift)°")
                #expect((0.75...1.3).contains(satB / satA), "\(def.key) skin \(tone) saturation ratio \(satB / satA)")
            } else {
                #expect(abs(b.y - a.y) < 0.03, "\(def.key) pale skin \(tone) chroma \(a.y) → \(b.y)")
            }
        }
    }

    @Test("Highlights roll off instead of clipping", arguments: looks)
    func highlightRollOff(_ def: LookDefinition) {
        let out = engine(def).apply(RGB(repeating: 4.0))   // +4.5 stops over mid-gray
        let encoded = ColorMath.encodeSRGB(out.max())
        #expect(encoded < 254.0 / 255.0, "\(def.key) +4.5 EV encodes to \(encoded * 255)")
    }

    @Test("Tone curve is monotonic and inside its black/white points", arguments: looks)
    func toneMonotonic(_ def: LookDefinition) {
        let curve = def.parameters.tone
        var last = -1.0
        for i in 0...400 {
            let x = 0.18 * pow(2, Double(i) / 400 * 18 - 10)   // −10…+8 stops
            let y = curve.apply(x)
            #expect(y > last, "\(def.key) not monotonic at \(x)")
            #expect(y >= curve.black && y <= curve.white)
            last = y
        }
    }

    @Test("Black point lift matches each look's intent")
    func blackPoints() {
        func blackOut(_ id: LookID) -> Double {
            ColorMath.encodeSRGB(LookEngine(LookRegistry.latest(id).parameters).apply(RGB(repeating: 0)).max()) * 255
        }
        // v2 (cinematic): every look keeps a slight lift so blacks are deep but never blocked;
        // Cream is the most matte, Night the deepest.
        #expect((9...16).contains(blackOut(.cream)), "cream black \(blackOut(.cream))")
        #expect((8...14).contains(blackOut(.punch)), "punch black \(blackOut(.punch))")
        #expect((4...9).contains(blackOut(.night)), "night black \(blackOut(.night))")
    }

    @Test("Output always lands in gamut", arguments: looks)
    func inGamut(_ def: LookDefinition) {
        let e = engine(def)
        let probes: [RGB] = [RGB(3, 0, 0), RGB(0, 2, 0), RGB(0, 0, 4), RGB(-0.1, 0.5, 0.2), RGB(10, 8, 0.1), RGB(0, 0, 0)]
        for p in probes {
            let o = e.apply(p)
            #expect(o.min() >= 0 && o.max() <= 1 && !o.x.isNaN && !o.y.isNaN && !o.z.isNaN, "\(def.key) \(p) → \(o)")
        }
    }

    @Test("Display-to-scene inverts the neutral develop")
    func displayToSceneRoundTrip() {
        let neutral = LookEngine(LookRegistry.latest(.neutral).parameters)
        for v in [0.01, 0.05, 0.18, 0.5, 1.5] {
            let display = neutral.apply(RGB(repeating: v))
            let encoded = RGB(ColorMath.encodeSRGB(display.x), ColorMath.encodeSRGB(display.y), ColorMath.encodeSRGB(display.z))
            let back = DisplayToScene.neutralInverse.sceneLinear(fromEncoded: encoded)
            #expect(abs(log2(back.x / v)) < 0.02, "round trip \(v) → \(back.x)")
        }
    }

    @Test("Cube matches direct evaluation")
    func cubeMatchesEngine() {
        let e = LookEngine(LookRegistry.latest(.cream).parameters)
        let cube = LookCube.bake(e, size: 17)
        // Grid points are exact.
        let n = 17, r = 8, g = 5, b = 12
        let i = ((b * n + g) * n + r) * 4
        let v = RGB(Double(r), Double(g), Double(b)) / Double(n - 1)
        let direct = e.apply(RGB(Shaper.decode(v.x), Shaper.decode(v.y), Shaper.decode(v.z)))
        #expect(abs(Double(cube.data[i]) - direct.x) < 1e-5)
        #expect(abs(Double(cube.data[i + 2]) - direct.z) < 1e-5)
        #expect(cube.data[i + 3] == 1)
    }
}

extension LookDefinition: CustomTestStringConvertible {
    public var testDescription: String { key }
}
