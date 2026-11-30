import CaptureKit
import DevelopCore
import DevelopKit
import Observation
import UIKit

/// Editor state (SPEC §8.3): the recipe being edited, undo/redo, debounced saving and fast
/// re-rendering from a decoded `EditSession`.
@MainActor @Observable
final class EditorModel {
    let photo: StoredPhoto
    /// Recipe when the editor opened (Cancel returns here).
    let opening: EditRecipe

    var recipe: EditRecipe {
        didSet {
            guard recipe != oldValue else { return }
            if !applyingHistory {
                // Coalesce a slider drag into one undo step.
                let now = Date.now.timeIntervalSinceReferenceDate
                if now - lastChange > 0.6 { undoStack.append(oldValue); redoStack.removeAll() }
                lastChange = now
            }
            scheduleRender()
            scheduleSave()
        }
    }
    /// Selected crop shape; nil for a crop made elsewhere that matches no preset.
    var cropPreset: CropPreset? = .original

    private(set) var image: UIImage?
    private(set) var neutralImage: UIImage?
    private(set) var loading = true
    private(set) var failed = false
    private(set) var undoStack: [EditRecipe] = []
    private(set) var redoStack: [EditRecipe] = []

    /// Persists the recipe (set by the view to `AppModel.updateRecipe`).
    var save: (EditRecipe) async -> Void
    private var session: Developer.EditSession?
    private var sessionKey: SessionKey?
    private var applyingHistory = false
    private var lastChange: TimeInterval = 0
    private var renderTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var neutralKey: EditRecipe?
    /// Oriented, uncropped size of the session image (for crop presets).
    private var orientedSize: CGSize = .zero

    nonisolated static let previewDimension = 2048

    struct SessionKey: Equatable { var look: LookID; var version: Int; var nr: NoiseReductionLevel }

    init(photo: StoredPhoto, save: @escaping (EditRecipe) async -> Void = { _ in }) {
        self.photo = photo
        self.opening = photo.recipe
        self.recipe = photo.recipe
        self.save = save
        self.cropPreset = CropPreset.matching(photo.recipe.crop)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isEdited: Bool {
        !recipe.adjustments.isZero || recipe.crop != nil || recipe.orientation != ImageOrientation()
            || recipe.sharpen != .standard || recipe.noiseReduction != .auto
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(recipe)
        applyingHistory = true; recipe = previous; applyingHistory = false
        cropPreset = CropPreset.matching(recipe.crop)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(recipe)
        applyingHistory = true; recipe = next; applyingHistory = false
        cropPreset = CropPreset.matching(recipe.crop)
    }

    /// Back to the look as shot: no adjustments, no crop.
    func revert() {
        lastChange = 0
        recipe = EditRecipe(look: opening.look, lookVersion: opening.lookVersion, grainSeed: opening.grainSeed)
        cropPreset = .original
    }

    /// Cancel: restore the recipe the editor opened with.
    func cancel() async {
        saveTask?.cancel()
        if photo.recipe != opening || recipe != opening { await save(opening) }
    }

    /// Done: write any pending change now.
    func finish() async {
        saveTask?.cancel()
        if recipe != photo.recipe { await save(recipe) }
    }

    func setLook(_ look: LookID) {
        guard look != recipe.look else { return }
        lastChange = 0
        recipe.look = look
        recipe.lookVersion = LookRegistry.latest(look).version
    }

    func useNewLookVersion() {
        lastChange = 0
        recipe.lookVersion = LookRegistry.latest(recipe.look).version
    }

    // MARK: Geometry

    func rotate() {
        lastChange = 0
        recipe.orientation.quarterTurns = (recipe.orientation.quarterTurns + 1) % 4
        orientedSize = CGSize(width: orientedSize.height, height: orientedSize.width)
        applyCrop(cropPreset ?? .original)
    }

    func flipHorizontal() { lastChange = 0; recipe.orientation.flipHorizontal.toggle() }
    func flipVertical() { lastChange = 0; recipe.orientation.flipVertical.toggle() }

    var straighten: Double {
        get { recipe.crop?.straighten ?? 0 }
        set {
            var crop = recipe.crop ?? CropRect(x: 0, y: 0, width: 1, height: 1)
            crop.straighten = newValue
            recipe.crop = (crop.straighten == 0 && cropPreset == .original) ? nil : crop
        }
    }

    func applyCrop(_ preset: CropPreset) {
        cropPreset = preset
        let angle = recipe.crop?.straighten ?? 0
        guard let aspect = preset.aspect, orientedSize.width > 0 else {
            recipe.crop = angle == 0 ? nil : CropRect(x: 0, y: 0, width: 1, height: 1, straighten: angle)
            return
        }
        let imageAspect = orientedSize.width / orientedSize.height
        var w = 1.0, h = 1.0
        if imageAspect > aspect { w = aspect / imageAspect } else { h = imageAspect / aspect }
        recipe.crop = CropRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h, straighten: angle)
    }

    // MARK: Rendering

    func start() async {
        await ensureSession()
        await renderNow()
    }

    private func ensureSession() async {
        let key = SessionKey(look: recipe.look, version: recipe.lookVersion, nr: recipe.noiseReduction)
        guard key != sessionKey else { return }
        let photo = self.photo, recipe = self.recipe
        let source: DevelopSource = photo.meta.kind == .bayerRAW ? .rawFile(photo.originalURL) : .processed(photo.originalURL)
        let made = await Task.detached(priority: .userInitiated) {
            try? Developer.shared.makeSession(source, recipe: recipe, maxDimension: Self.previewDimension)
        }.value
        guard let made else { failed = true; loading = false; return }
        session = made
        sessionKey = key
        var plain = recipe
        plain.crop = nil
        orientedSize = Developer.shared.render(made, recipe: plain).extent.size
    }

    private func scheduleRender() {
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            await self?.ensureSession()
            guard !Task.isCancelled else { return }
            await self?.renderNow()
        }
    }

    private func renderNow() async {
        guard let session else { return }
        let recipe = self.recipe
        let rendered = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let image = Developer.shared.render(session, recipe: recipe)
            return (try? Developer.shared.cgImage(image)).map { UIImage(cgImage: $0) }
        }.value
        guard !Task.isCancelled, let rendered else { return }
        image = rendered
        loading = false
    }

    /// The neutral develop with the same geometry, for press-and-hold compare.
    func prepareCompare() async {
        guard let session else { return }
        var neutral = EditRecipe(look: .neutral, crop: recipe.crop, orientation: recipe.orientation, grainSeed: recipe.grainSeed)
        neutral.sharpen = recipe.sharpen
        guard neutral != neutralKey else { return }
        neutralKey = neutral
        let recipe = neutral
        neutralImage = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let image = Developer.shared.render(session, recipe: recipe)
            return (try? Developer.shared.cgImage(image)).map { UIImage(cgImage: $0) }
        }.value
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let recipe = self.recipe
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.save(recipe)
        }
    }
}

enum CropPreset: String, CaseIterable, Identifiable {
    case original, fourThree, threeTwo, square, sixteenNine, nineSixteen, threeFour
    var id: Self { self }

    var title: String {
        switch self {
        case .original: "Original"
        case .fourThree: "4:3"
        case .threeFour: "3:4"
        case .threeTwo: "3:2"
        case .square: "1:1"
        case .sixteenNine: "16:9"
        case .nineSixteen: "9:16"
        }
    }

    /// Width ÷ height, nil = uncropped.
    var aspect: Double? {
        switch self {
        case .original: nil
        case .fourThree: 4.0 / 3
        case .threeFour: 3.0 / 4
        case .threeTwo: 3.0 / 2
        case .square: 1
        case .sixteenNine: 16.0 / 9
        case .nineSixteen: 9.0 / 16
        }
    }

    static func matching(_ crop: CropRect?) -> CropPreset? {
        guard let crop, crop.width < 1 || crop.height < 1 else { return .original }
        return nil
    }
}
