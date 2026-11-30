import CaptureKit
import DevelopCore
import Foundation
import Testing
@testable import CameraApp

private func photo(_ date: Date, look: LookID = .cream) -> StoredPhoto {
    let meta = PhotoMeta(captureDate: date, originalFile: "original.dng", kind: .bayerRAW, source: .camera)
    return StoredPhoto(meta: meta, recipe: EditRecipe(look: look), folder: URL(fileURLWithPath: "/tmp/none"))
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

    @Test func lookChangeIsItsOwnStepAndRevertClearsEdits() {
        let model = EditorModel(photo: photo(.now))
        model.recipe.adjustments.contrast = 0.3
        model.setLook(.punch)
        #expect(model.undoStack.count == 2)
        #expect(model.recipe.lookVersion == LookRegistry.latest(.punch).version)
        model.revert()
        #expect(model.recipe.look == .cream)
        #expect(!model.isEdited)
    }
}
