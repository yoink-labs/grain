import DevelopCore
import SwiftUI

/// The Tone / Color / Texture sliders (SPEC §4.4), shared by the camera's Adjust sheet and
/// the editor. Values are relative to the look: 0 = the look as designed.
struct AdjustPanel: View {
    @Binding var adjustments: Adjustments
    /// Shown under "More" in the camera sheet and the editor.
    var sharpen: Binding<SharpenLevel>?
    var noiseReduction: Binding<NoiseReductionLevel>?
    @State private var segment: Segment = .tone

    enum Segment: String, CaseIterable, Identifiable {
        case tone = "Tone", color = "Color", texture = "Texture", more = "More"
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: 18) {
            SegmentBar(selection: $segment, segments: segments)
            Group {
                switch segment {
                case .tone:
                    FineSlider(title: "Exposure", value: $adjustments.exposure, range: -2...2, format: .ev)
                    FineSlider(title: "Contrast", value: $adjustments.contrast)
                    FineSlider(title: "Highlights", value: $adjustments.highlights)
                    FineSlider(title: "Shadows", value: $adjustments.shadows)
                case .color:
                    FineSlider(title: "Warmth", value: $adjustments.warmth)
                    FineSlider(title: "Tint", value: $adjustments.tint)
                    FineSlider(title: "Saturation", value: $adjustments.saturation)
                    FineSlider(title: "Split", value: $adjustments.split)
                case .texture:
                    FineSlider(title: "Grain", value: $adjustments.grain)
                    GrainSizePicker(size: $adjustments.grainSize)
                    FineSlider(title: "Halation", value: $adjustments.halation)
                    FineSlider(title: "Fade", value: $adjustments.fade, range: 0...1)
                case .more:
                    if let sharpen {
                        OptionRow(title: "Sharpen", selection: sharpen, options: SharpenLevel.allCases) {
                            switch $0 { case .low: "Low"; case .standard: "Standard"; case .high: "High" }
                        }
                    }
                    if let noiseReduction {
                        OptionRow(title: "Noise reduction", selection: noiseReduction, options: NoiseReductionLevel.allCases) {
                            $0.rawValue.capitalized
                        }
                    }
                }
            }
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.18), value: segment)
    }

    private var segments: [Segment] {
        sharpen == nil && noiseReduction == nil ? [.tone, .color, .texture] : Segment.allCases
    }
}

struct SegmentBar<S: Hashable & Identifiable & RawRepresentable>: View where S.RawValue == String {
    @Binding var selection: S
    let segments: [S]
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(segments) { s in
                Button { selection = s } label: {
                    Text(s.rawValue)
                        .font(.system(size: 13, weight: selection == s ? .semibold : .regular))
                        .foregroundStyle(selection == s ? .black : .white.opacity(0.7))
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if selection == s {
                                Capsule().fill(Theme.accent).matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                        // The whole 44 pt cell is tappable, not just the word.
                        .padding(.vertical, 3).padding(.horizontal, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == s ? .isSelected : [])
            }
        }
        .padding(.horizontal, 1)
        .background(.white.opacity(0.07), in: Capsule())
        .animation(.smooth(duration: 0.25), value: selection)
    }
}

/// A calm, precise slider: centre detent, value readout, double-tap to reset.
struct FineSlider: View {
    enum Format { case percent, ev, degrees }

    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -1...1
    var format: Format = .percent
    @State private var dragStart: Double?

    private var zero: Double { min(max(0, range.lowerBound), range.upperBound) }
    private var fraction: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }
    private var zeroFraction: Double { (zero - range.lowerBound) / (range.upperBound - range.lowerBound) }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14)).foregroundStyle(.white.opacity(0.88))
                Spacer()
                Text(readout)
                    .font(Theme.mono(13))
                    .foregroundStyle(value == zero ? Theme.tertiaryText : Theme.accent)
            }
            GeometryReader { proxy in
                let w = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14)).frame(height: 2)
                    // Fill from the zero point to the value.
                    let a = min(fraction, zeroFraction) * w, b = max(fraction, zeroFraction) * w
                    Capsule().fill(Theme.accent).frame(width: max(0, b - a), height: 2).offset(x: a)
                    Rectangle().fill(.white.opacity(0.4)).frame(width: 1, height: 8).offset(x: zeroFraction * w - 0.5)
                    Circle().fill(.white)
                        .frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                        .offset(x: fraction * w - 9)
                }
                .frame(height: 24)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let start = dragStart ?? value
                            if dragStart == nil { dragStart = value }
                            let span = range.upperBound - range.lowerBound
                            var v = start + Double(g.translation.width / w) * span
                            v = min(max(v, range.lowerBound), range.upperBound)
                            // Detent at zero.
                            if abs(v - zero) < span * 0.015 { v = zero }
                            if v == zero && value != zero { UISelectionFeedbackGenerator().selectionChanged() }
                            value = (v * 100).rounded() / 100
                        }
                        .onEnded { _ in dragStart = nil }
                )
                .onTapGesture(count: 2) { value = zero }
            }
            .frame(height: 24)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(readout)
        .accessibilityHint("Swipe up or down to adjust. Double-tap with two fingers to reset.")
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) / 40
            value = min(max(value + (direction == .increment ? step : -step), range.lowerBound), range.upperBound)
        }
    }

    private var readout: String {
        switch format {
        case .ev:
            return value == 0 ? "0.0" : String(format: "%+.1f", value)
        case .degrees:
            return value == 0 ? "0°" : String(format: "%+.1f°", value)
        case .percent:
            let v = Int((value * 100).rounded())
            return range.lowerBound < 0 && v > 0 ? "+\(v)" : "\(v)"
        }
    }
}

struct GrainSizePicker: View {
    @Binding var size: Adjustments.GrainSize?
    var body: some View {
        HStack {
            Text("Grain size").font(.system(size: 14)).foregroundStyle(.white.opacity(0.88))
            Spacer()
            HStack(spacing: 6) {
                ForEach([nil] + Adjustments.GrainSize.allCases.map(Optional.some), id: \.self) { option in
                    let selected = size == option
                    Button { size = option } label: {
                        Text(option.map { $0.rawValue.capitalized } ?? "Look")
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .black : .white.opacity(0.75))
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.white.opacity(0.08)), in: Capsule())
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct OptionRow<T: Hashable>: View {
    let title: String
    @Binding var selection: T
    let options: [T]
    let label: (T) -> String

    var body: some View {
        HStack {
            Text(title).font(.system(size: 14)).foregroundStyle(.white.opacity(0.88))
            Spacer()
            HStack(spacing: 6) {
                ForEach(options, id: \.self) { option in
                    let selected = selection == option
                    Button { selection = option } label: {
                        Text(label(option))
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .black : .white.opacity(0.75))
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.white.opacity(0.08)), in: Capsule())
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Short-screen version of `AdjustPanel` (Duo outer display, small phones): one row of
/// parameter chips and a single slider for the selected one, like the Photos editor.
struct CompactAdjustPanel: View {
    @Binding var adjustments: Adjustments
    var sharpen: Binding<SharpenLevel>?
    var noiseReduction: Binding<NoiseReductionLevel>?
    @State private var selected: Parameter = .exposure

    enum Parameter: String, CaseIterable, Identifiable {
        case exposure, contrast, highlights, shadows, warmth, tint, saturation, split, grain, halation, fade, more
        var id: Self { self }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .exposure: "plusminus.circle"
            case .contrast: "circle.lefthalf.filled"
            case .highlights: "sun.max"
            case .shadows: "moon"
            case .warmth: "thermometer.medium"
            case .tint: "drop"
            case .saturation: "paintpalette"
            case .split: "circle.grid.cross"
            case .grain: "circle.dotted"
            case .halation: "sun.haze"
            case .fade: "circle.bottomhalf.filled"
            case .more: "ellipsis.circle"
            }
        }
        var keyPath: WritableKeyPath<Adjustments, Double>? {
            switch self {
            case .exposure: \.exposure
            case .contrast: \.contrast
            case .highlights: \.highlights
            case .shadows: \.shadows
            case .warmth: \.warmth
            case .tint: \.tint
            case .saturation: \.saturation
            case .split: \.split
            case .grain: \.grain
            case .halation: \.halation
            case .fade: \.fade
            case .more: nil
            }
        }
        var range: ClosedRange<Double> { switch self { case .exposure: -2...2; case .fade: 0...1; default: -1...1 } }
        var format: FineSlider.Format { self == .exposure ? .ev : .percent }
    }

    var body: some View {
        VStack(spacing: 12) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Parameter.allCases) { p in chip(p).id(p) }
                    }
                    .padding(.horizontal, 2)
                }
                // Scroll only as far as needed to show the chip, so it doesn't slide away from the finger.
                .onChange(of: selected) { _, p in withAnimation { proxy.scrollTo(p) } }
            }
            Group {
                if let keyPath = selected.keyPath {
                    FineSlider(title: selected.title, value: $adjustments[dynamicMember: keyPath], range: selected.range, format: selected.format)
                } else {
                    VStack(spacing: 0) {
                        GrainSizePicker(size: $adjustments.grainSize)
                        if let sharpen {
                            OptionRow(title: "Sharpen", selection: sharpen, options: SharpenLevel.allCases) {
                                switch $0 { case .low: "Low"; case .standard: "Standard"; case .high: "High" }
                            }
                        }
                        if let noiseReduction {
                            OptionRow(title: "Noise", selection: noiseReduction, options: NoiseReductionLevel.allCases) { $0.rawValue.capitalized }
                        }
                    }
                }
            }
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.15), value: selected)
    }

    private func chip(_ p: Parameter) -> some View {
        let isSelected = p == selected
        let changed = p.keyPath.map { adjustments[keyPath: $0] != 0 } ?? false
        return Button { selected = p } label: {
            VStack(spacing: 4) {
                Image(systemName: p.symbol).font(.system(size: 17))
                    .frame(width: 40, height: 40)
                    .background(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.white.opacity(0.08)), in: Circle())
                    .foregroundStyle(isSelected ? .black : .white.opacity(0.85))
                    .overlay(alignment: .topTrailing) {
                        if changed && !isSelected { Circle().fill(Theme.accent).frame(width: 6, height: 6) }
                    }
                Text(p.title).font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.accent : Theme.secondaryText)
            }
            .frame(width: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(p.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

