import Foundation
import Testing
@testable import WordPressMediaLibrary

@MainActor
@Suite("MediaDetailViewModel")
struct MediaDetailViewModelTests {
    @Test func successfulSaveShowsServerValueClearsPendingAndTracksEdit() async throws {
        let initial = MediaItem.imageFixture(id: 7, rawTitle: "Original")
        let fixture = MediaDetailTestFixture(media: initial)
        fixture.backend.updateHandler = { id, field, _ in
            #expect(id == 7)
            #expect(field == .title)
            return MediaItem.imageFixture(id: 7, rawTitle: "Normalized Server Title")
        }

        fixture.viewModel.commitField(.title, value: "User Typed Title")
        try await waitUntil { !fixture.viewModel.inFlightSaveFields.contains(.title) }

        #expect(fixture.viewModel.displayValue(for: .title) == "Normalized Server Title")
        #expect(fixture.viewModel.display.title == "Normalized Server Title")
        #expect(fixture.viewModel.pendingValues[.title] == nil)
        #expect(fixture.noticePresenter.notices.isEmpty)
        #expect(
            fixture.tracker.events.contains {
                if case .mediaLibraryEditedItemMetadata = $0 { return true }
                return false
            }
        )
    }

    @Test func failedSaveKeepsAttemptedValueAndPostsNotice() async throws {
        let initial = MediaItem.imageFixture(id: 8, rawCaption: "Old caption")
        let fixture = MediaDetailTestFixture(media: initial)
        fixture.backend.updateError = FakeMediaBackendError.injected("Server unavailable")

        fixture.viewModel.commitField(.caption, value: "Draft caption")
        try await waitUntil { !fixture.viewModel.inFlightSaveFields.contains(.caption) }

        #expect(fixture.viewModel.displayValue(for: .caption) == "Draft caption")
        #expect(fixture.viewModel.pendingValues[.caption] == "Draft caption")
        #expect(fixture.noticePresenter.notices.count == 1)
        #expect(fixture.noticePresenter.notices.first?.title == "Unable to save changes")
        #expect(fixture.noticePresenter.notices.first?.message == "Server unavailable")
        #expect(
            !fixture.tracker.events.contains {
                if case .mediaLibraryEditedItemMetadata = $0 { return true }
                return false
            }
        )
    }

    @Test func successfulDeleteTracksEventAndRequestsPop() async {
        let initial = MediaItem.imageFixture(id: 9)
        let fixture = MediaDetailTestFixture(media: initial)

        await fixture.viewModel.delete()

        #expect(fixture.viewModel.shouldPop)
        #expect(!fixture.viewModel.isDeleting)
        #expect(fixture.viewModel.deleteErrorMessage == nil)
        #expect(
            fixture.tracker.events.contains {
                if case .mediaLibraryDeletedItems(let count) = $0 { return count == 1 }
                return false
            }
        )
    }
}
