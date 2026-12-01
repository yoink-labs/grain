import CaptureKit
import DevelopCore
import Foundation
import Testing
@testable import CameraApp

private func photo(_ date: Date, recipe: EditRecipe = EditRecipe(look: .cream)) -> StoredPhoto {
    let meta = PhotoMeta(captureDate: date, originalFile: "original.dng", kind: .bayerRAW, source: .camera)
    return StoredPhoto(meta: meta, recipe: recipe, folder: URL(fileURLWithPath: "/tmp/none"))
}

/// Gallery day headers (SPEC §8.1).
struct DaySectionTests {
    @Test func groupsByDayNewestFirst() {
        let now = Date.now
        let cal = Calendar.current
        let yesterday = cal.date(byAdding: .day, value: -1, to: now)!
        let old = cal.date(byAdding: .day, value: -40, to: now)!
        let sections = DaySection.group([photo(old), photo(now), photo(yesterday), photo(now.addingTimeInterval(-60))])
        #expect(sections.map(\.photos.count) == [2, 1, 1])
        #expect(sections[0].title == "Today")
        #expect(sections[1].title == "Yesterday")
    }
}

/// Editor history (SPEC §8.3).
@MainActor
struct EditorModelTests {
    @Test func sliderDragIsOneUndoStepAndRedoWorks() {
        let model = EditorModel(photo: photo(.now))
        model.recipe.adjustments.exposure = 0.1
        model.recipe.adjustments.exposure = 0.2   // same drag: coalesced
        #expect(model.undoStack.count == 1)
        model.undo()
        #expect(model.recipe.adjustments.exposure == 0)
        #expect(model.canRedo)
        model.redo()
        #expect(model.recipe.adjustments.exposure == 0.2)
    }

    /// The viewfinder's framing is how the photo was shot: not an edit, and Revert keeps it.
    @Test func lookChangeIsItsOwnStepAndRevertGoesBackToTheShot() {
        var shot = EditRecipe(look: .cream, crop: CropRect(x: 0.125, y: 0, width: 0.75, height: 1))
        shot.shotCrop = shot.crop
        let model = EditorModel(photo: photo(.now, recipe: shot))
        #expect(!model.isEdited)
        model.recipe.adjustments.contrast = 0.3
        model.setLook(.punch)
        #expect(model.undoStack.count == 2)
        #expect(model.recipe.lookVersion == LookRegistry.latest(.punch).version)
        model.revert()
        #expect(model.recipe.look == .cream)
        #expect(model.recipe.crop == shot.crop)
        #expect(!model.isEdited)
    }

    /// Drafts go to disk only, and Cancel leaves the opening recipe on disk even when a draft
    /// was still being written as Cancel was tapped.
    @Test func draftsStayOnDiskAndCancelRestoresTheOpeningRecipe() async throws {
        var saved: [EditRecipe] = []
        var disk: EditRecipe?
        let model = EditorModel(photo: photo(.now)) { recipe in saved.append(recipe); disk = recipe }
        model.saveDraft = { recipe in
            // A slow write (store busy) that, like a real one, doesn't stop when cancelled.
            await Task.detached { try? await Task.sleep(for: .milliseconds(300)) }.value
            disk = recipe
        }
        model.recipe.adjustments.exposure = 0.5
        try await Task.sleep(for: .milliseconds(450))        // the 0.5 draft is being written
        model.recipe.adjustments.exposure = 0.9
        await model.cancel()
        try await Task.sleep(for: .milliseconds(400))        // let any stray write land
        #expect(disk == model.opening)
        #expect(saved == [model.opening])   // no library / thumbnail work while editing
    }
}

/// Night chip gating (SPEC §7.3): real low-light metering with 2 s hysteresis.
struct LowLightGateTests {
    @Test func daylightNeverShowsTheChip() {
        var gate = LowLightGate()
        // Sunny: ISO 50, 1/2000 s, f/1.6 → EV ≈ 13.
        let ev = SceneLight.ev100(iso: 50, exposureDuration: 1.0 / 2000, aperture: 1.6)
        for t in stride(from: 0.0, through: 10, by: 0.5) { #expect(gate.update(ev: ev, at: t) == nil) }
        #expect(!gate.isLowLight)
    }

    @Test func nightShowsAfterTwoSecondsAndHidesAfterTwoBright() {
        var gate = LowLightGate()
        // Night street: ISO 1600, 1/15 s, f/1.6 → EV ≈ 1.3.
        let night = SceneLight.ev100(iso: 1600, exposureDuration: 1.0 / 15, aperture: 1.6)
        #expect(gate.update(ev: night, at: 0) == nil)
        #expect(gate.update(ev: night, at: 1.9) == nil)
        #expect(gate.update(ev: night, at: 2.0) == true)
        // Brief bright reading (someone's phone screen) doesn't hide it.
        #expect(gate.update(ev: 9, at: 2.5) == nil)
        #expect(gate.update(ev: night, at: 3) == nil)
        #expect(gate.update(ev: 9, at: 4) == nil)
        #expect(gate.update(ev: 9, at: 6) == false)
    }

    @Test func missingMeteringIsNotDark() {
        var gate = LowLightGate()
        for t in stride(from: 0.0, through: 5, by: 0.5) { #expect(gate.update(ev: nil, at: t) == nil) }
    }
}
