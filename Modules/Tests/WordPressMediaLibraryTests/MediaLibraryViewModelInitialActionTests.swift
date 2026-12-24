import Testing

@testable import WordPressMediaLibrary

@MainActor
struct MediaLibraryViewModelInitialActionTests {
    @Test func takeInitialActionReturnsOpenPhotosPickerOnceWithoutStartingALoad() {
        let fixture = MediaLibraryTestFixture(
            capabilities: .allEnabled,
            initialAction: .openPhotosPicker
        )

        #expect(fixture.viewModel.takeInitialAction() == .openPhotosPicker)
        #expect(fixture.viewModel.takeInitialAction() == nil)
    }

    @Test func takeInitialActionReturnsNilAndConsumesWhenUploadIsUnsupported() {
        let capabilities = MediaLibraryCapabilities(
            supportsAltEditing: true,
            supportsMetadataEditing: true,
            supportsDeletion: true,
            supportsUpload: false
        )
        let fixture = MediaLibraryTestFixture(
            capabilities: capabilities,
            initialAction: .openPhotosPicker
        )

        #expect(fixture.viewModel.takeInitialAction() == nil)
        #expect(fixture.viewModel.takeInitialAction() == nil)
    }

    @Test func takeInitialActionReturnsNilWhenNoInitialActionWasProvided() {
        let fixture = MediaLibraryTestFixture(
            capabilities: .allEnabled,
            initialAction: nil
        )

        #expect(fixture.viewModel.takeInitialAction() == nil)
    }

    @Test func takeInitialActionReturnsOpenPhotosPickerAfterFirstLoadFails() async {
        let fixture = MediaLibraryTestFixture(
            capabilities: .allEnabled,
            initialAction: .openPhotosPicker
        )
        fixture.list.refreshError = FakeMediaBackendError.injected("load failed")

        await fixture.viewModel.loadIfNeeded()

        #expect(fixture.viewModel.error != nil)
        #expect(fixture.viewModel.takeInitialAction() == .openPhotosPicker)
        #expect(fixture.viewModel.takeInitialAction() == nil)
    }

    @Test func enteringSelectionModeDropsPendingInitialAction() {
        let fixture = MediaLibraryTestFixture(
            capabilities: .allEnabled,
            initialAction: .openPhotosPicker
        )

        fixture.viewModel.enterSelectionMode()

        #expect(!fixture.viewModel.hasPendingInitialAction)
        #expect(fixture.viewModel.takeInitialAction() == nil)
    }
}
