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

    /// Persists the recipe for good (set by the view to `AppModel.updateRecipe`: library + thumbnail).
    var save: (EditRecipe) async -> Void
    /// Writes a draft to disk while editing. Disk only, so no thumbnail or library re-render
    /// competes with the preview for the GPU.
    var saveDraft: (EditRecipe) async -> Void = { _ in }
    /// The recipe last written to disk.
    private var storedRecipe: EditRecipe
    private var session: Developer.EditSession?
    private var sessionKey: SessionKey?
    private var sessionTask: Task<Void, Never>?
    private var applyingHistory = false
    private var lastChange: TimeInterval = 0
    private var renderTask: Task<Void, Never>?
    private var renderPending = false
    private var saveTask: Task<Void, Never>?
    private var neutralKey: EditRecipe?
    /// Upright, uncropped size of the session image (for crop presets).
    private var sourceSize: CGSize = .zero
    private var orientedSize: CGSize {
        recipe.orientation.quarterTurns % 2 == 0 ? sourceSize : CGSize(width: sourceSize.height, height: sourceSize.width)
    }
    /// Longest edge of the editing proxy in pixels. Export develops the full-resolution original separately.
    private var previewDimension = EditorModel.maxPreviewDimension

    nonisolated static let maxPreviewDimension = 1600

    /// A proxy about the size of the screen in pixels, so each render stays cheap.
    nonisolated static func previewDimension(longestEdge points: CGFloat, scale: CGFloat) -> Int {
        min(maxPreviewDimension, max(512, Int((points * scale).rounded(.up))))
    }

    /// What the decoded proxy depends on: the RAW decoder's noise reduction. Looks that share it
    /// share a decode; processed originals never need a new one.
    struct SessionKey: Equatable { var base = 0.0; var perStop = 0.0; var level = NoiseReductionLevel.auto }

    private var wantedSessionKey: SessionKey {
        guard photo.meta.kind == .bayerRAW else { return SessionKey() }
        let detail = recipe.resolvedParameters.detail
        return SessionKey(base: detail.noiseReductionBase, perStop: detail.noiseReductionPerStop, level: recipe.noiseReduction)
    }

    init(photo: StoredPhoto, save: @escaping (EditRecipe) async -> Void = { _ in }) {
        self.photo = photo
        self.opening = photo.recipe
        self.recipe = photo.recipe
        self.storedRecipe = photo.recipe
        self.save = save
        self.cropPreset = CropPreset.matching(photo.recipe.crop)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isEdited: Bool { recipe.isEdited }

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

    /// Back to the look as shot: no adjustments, the viewfinder's framing.
    func revert() {
        lastChange = 0
        var asShot = EditRecipe(look: opening.look, lookVersion: opening.lookVersion, crop: opening.shotCrop, grainSeed: opening.grainSeed)
        asShot.shotCrop = opening.shotCrop
        recipe = asShot
        cropPreset = CropPreset.matching(recipe.crop)
    }

    /// Cancel: restore the recipe the editor opened with.
    func cancel() async {
        await settleDraft()
        if storedRecipe != opening { await save(opening) }
    }

    /// Done: write any pending change now.
    func finish() async {
        await settleDraft()
        if recipe != opening || storedRecipe != opening { await save(recipe) }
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
        if let preset = cropPreset {
            applyCrop(preset)
        } else {
            recipe.crop = recipe.crop?.rotated(quarterTurns: 1)   // a free crop (e.g. as shot) turns with the image
        }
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

    /// Decodes the proxy (`previewDimension` pixels on the long edge) and renders the first image.
    func start(previewDimension: Int = EditorModel.maxPreviewDimension) async {
        self.previewDimension = previewDimension
        await loadSession()
    }

    /// Decodes the original into an editing session off the main actor, then renders from it.
    private func loadSession() async {
        let key = wantedSessionKey
        let recipe = self.recipe, dimension = previewDimension
        let source: DevelopSource = photo.meta.kind == .bayerRAW ? .rawFile(photo.originalURL) : .processed(photo.originalURL)
        let loaded = await Task.detached(priority: .userInitiated) { () -> (session: Developer.EditSession, size: CGSize)? in
            guard let session = try? Developer.shared.makeSession(source, recipe: recipe, maxDimension: dimension) else { return nil }
            var upright = recipe
            upright.crop = nil
            upright.orientation = ImageOrientation()
            return (session, Developer.shared.render(session, recipe: upright).extent.size)
        }.value
        sessionTask = nil
        guard let loaded else {
            // Keep editing on the decode we have rather than retrying on every change.
            if session == nil { failed = true; loading = false } else { sessionKey = key }
            return
        }
        session = loaded.session
        sessionKey = key
        sourceSize = loaded.size
        neutralKey = nil
        scheduleRender()
    }

    /// Asks for a render of the current recipe and returns at once. One render runs at a time;
    /// changes made meanwhile collapse into a single render of the latest recipe. A change that
    /// needs a new decode (noise reduction) renders from the current session until it's ready.
    private func scheduleRender() {
        renderPending = true
        guard session != nil else { return }
        if sessionKey != wantedSessionKey, sessionTask == nil {
            sessionTask = Task { [weak self] in await self?.loadSession() }
        }
        if renderTask == nil {
            renderTask = Task { [weak self] in await self?.drainRenders() }
        }
    }

    private func drainRenders() async {
        while renderPending, let session {
            renderPending = false
            let recipe = self.recipe
            let rendered = await Task.detached(priority: .userInitiated) { Self.image(session, recipe) }.value
            if let rendered { image = rendered; loading = false }
        }
        renderTask = nil
    }

    nonisolated private static func image(_ session: Developer.EditSession, _ recipe: EditRecipe) -> UIImage? {
        (try? Developer.shared.cgImage(Developer.shared.render(session, recipe: recipe))).map { UIImage(cgImage: $0) }
    }

    /// The neutral develop with the same geometry, for press-and-hold compare.
    func prepareCompare() async {
        guard let session else { return }
        var neutral = EditRecipe(look: .neutral, crop: recipe.crop, orientation: recipe.orientation, grainSeed: recipe.grainSeed)
        neutral.sharpen = recipe.sharpen
        guard neutral != neutralKey else { return }
        neutralKey = neutral
        let recipe = neutral
        neutralImage = await Task.detached(priority: .userInitiated) { Self.image(session, recipe) }.value
    }

    /// Drafts are written one after another: each waits for the one before, so a write that
    /// was already under way always lands before Cancel or Done writes the final recipe.
    private func scheduleSave() {
        let previous = saveTask
        previous?.cancel()
        let recipe = self.recipe
        saveTask = Task { [weak self] in
            await previous?.value
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            await self.saveDraft(recipe)
            self.storedRecipe = recipe
        }
    }

    /// Drops a pending draft and waits for any already being written.
    private func settleDraft() async {
        saveTask?.cancel()
        await saveTask?.value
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
