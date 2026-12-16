import Testing

@testable import WordPressMediaLibrary

@MainActor
struct MediaLibraryViewModelCapabilitiesTests {
    @Test func canAddMediaIsTrueWhenCapabilitiesSupportUpload() {
        let capabilities = MediaLibraryCapabilities(
            supportsAltEditing: false,
            supportsMetadataEditing: false,
            supportsDeletion: false,
            supportsUpload: true
        )
        let fixture = MediaLibraryTestFixture(capabilities: capabilities)

        #expect(fixture.viewModel.canAddMedia)
    }

    @Test func canAddMediaIsFalseWhenCapabilitiesDoNotSupportUpload() {
        let capabilities = MediaLibraryCapabilities(
            supportsAltEditing: true,
            supportsMetadataEditing: true,
            supportsDeletion: true,
            supportsUpload: false
        )
        let fixture = MediaLibraryTestFixture(capabilities: capabilities)

        #expect(!fixture.viewModel.canAddMedia)
    }
}
