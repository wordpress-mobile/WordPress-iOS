import Foundation
import CoreGraphics
import WordPressAPI
import WordPressAPIInternal

/// Display model for a single grid cell.
struct MediaGridItem: Identifiable, Equatable {
    let id: Int64
    let kind: MediaKind?
    let displayTitle: String
    let imageSource: MediaImageSource
    let aspectRatio: CGFloat? // image kind only; width / height
    let durationString: String? // video kind only
    let state: State
    let accessibilityLabel: String

    enum State: Equatable {
        case loaded(isUpToDate: Bool)
        case loading
        case error(message: String)

        init(_ state: MediaListItem.State) {
            switch state {
            case .loaded(let isUpToDate):
                self = .loaded(isUpToDate: isUpToDate)
            case .loading:
                self = .loading
            case .error(let message):
                self = .error(message: message)
            }
        }
    }

    init(item: MediaListItem, requiresOriginalImageFiles: Bool = false) {
        let state = State(item.state)
        if let media = item.media {
            self.init(
                media: media,
                id: item.id,
                state: state,
                requiresOriginalImageFiles: requiresOriginalImageFiles
            )
        } else {
            self.init(placeholderID: item.id, state: state)
        }
    }

    /// Designated initializer for data-bearing states. Initializes every
    /// stored property exactly once. Reached only via `init(item:requiresOriginalImageFiles:)`.
    private init(
        media: MediaItem,
        id: Int64,
        state: State,
        requiresOriginalImageFiles: Bool
    ) {
        let kind = MediaKind.from(mimeType: media.mimeType)
        let payload = media.detailsPayload

        self.id = id
        self.kind = kind
        // Only audio and document tiles render a title; skip HTML/entity
        // conversion on images and videos so large loads stay fast.
        switch kind {
        case .audio, .document:
            self.displayTitle = MediaGridItem.makeTitle(media: media)
        case .image, .video:
            self.displayTitle = ""
        }
        self.state = state
        self.accessibilityLabel = MediaGridItem.makeAccessibilityLabel(media: media, kind: kind)

        self.imageSource = MediaImageSource.make(
            kind: kind,
            sourceUrl: media.sourceUrl,
            payload: payload,
            videoPressDetails: media.videoPressDetails,
            jetpackVideoPress: media.jetpackVideoPress,
            posterWidth: MediaPosterURL.tileWidth,
            requiresOriginalImageFiles: requiresOriginalImageFiles,
            originalImageDecodeSize: MediaImageSource.tileOriginalDecodeSize
        )

        switch kind {
        case .image:
            if case .image(let imageDetails) = payload, imageDetails.width > 0, imageDetails.height > 0 {
                self.aspectRatio = CGFloat(imageDetails.width) / CGFloat(imageDetails.height)
            } else {
                self.aspectRatio = nil
            }
            self.durationString = nil
        case .video:
            self.aspectRatio = nil
            if let videoPressDetails = media.videoPressDetails {
                self.durationString = MediaGridDuration.string(
                    forMilliseconds: videoPressDetails.videopress.duration
                )
            } else if case .video(let videoDetails) = payload {
                self.durationString = MediaGridDuration.string(forSeconds: videoDetails.length)
            } else {
                self.durationString = nil
            }
        case .audio, .document:
            self.aspectRatio = nil
            self.durationString = nil
        }
    }

    /// Designated initializer for data-less states. Initializes every
    /// stored property exactly once. The accessibility label branches on
    /// `state` because the same initializer covers both `.fetching` /
    /// `.missing` (genuinely loading) and `.failed` (error without data):
    /// VoiceOver shouldn't hear "Loading media" while the cell shows an
    /// error icon.
    private init(placeholderID id: Int64, state: State) {
        self.id = id
        self.kind = nil // unknown: no data to determine the media type
        self.displayTitle = ""
        self.imageSource = .none
        self.aspectRatio = nil
        self.durationString = nil
        self.state = state
        switch state {
        case .error:
            self.accessibilityLabel = Strings.accessibilityErrorMedia
        case .loading, .loaded:
            self.accessibilityLabel = Strings.accessibilityLoadingMedia
        }
    }

    private static func makeTitle(media: MediaItem) -> String {
        let plainTitle = MediaPlainText.from(media.renderedTitle)
        if !plainTitle.isEmpty { return plainTitle }
        let slug = media.slug.trimmingCharacters(in: .whitespacesAndNewlines)
        if !slug.isEmpty { return slug }
        if let filename = filename(from: media.sourceUrl), !filename.isEmpty {
            return filename
        }
        return Strings.untitled
    }

    private static func makeAccessibilityLabel(media: MediaItem, kind: MediaKind) -> String {
        // The DateFormatter applies the user's locale + time zone, so a UTC
        // `dateGmt` renders as local time, matching the V1 cell view-model's
        // behavior.
        let date = MediaGridItem.accessibilityDateFormatter.string(from: media.dateGmt)
        switch kind {
        case .image:
            return String.localizedStringWithFormat(Strings.accessibilityLabelImage, date)
        case .video:
            return String.localizedStringWithFormat(Strings.accessibilityLabelVideo, date)
        case .audio:
            return String.localizedStringWithFormat(Strings.accessibilityLabelAudio, date)
        case .document:
            // V1 falls back to filename for documents; if filename can't be
            // derived, use the date so the row is still describable.
            let filenameOrDate = filename(from: media.sourceUrl) ?? date
            return String.localizedStringWithFormat(Strings.accessibilityLabelDocument, filenameOrDate)
        }
    }

    private static func filename(from sourceUrl: String) -> String? {
        guard let url = URL(string: sourceUrl) else { return nil }
        let last = url.lastPathComponent
        return last.isEmpty ? nil : last
    }

    private static let accessibilityDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .full
        formatter.timeStyle = .short
        return formatter
    }()
}

#if DEBUG
extension MediaGridItem {
    /// Test-only: build an item with an explicit `kind`, bypassing FFI entity
    /// construction. Exposed via `@testable import`.
    init(testID id: Int64, kind: MediaKind?, state: State = .loaded(isUpToDate: true)) {
        self.id = id
        self.kind = kind
        self.displayTitle = ""
        self.imageSource = .none
        self.aspectRatio = nil
        self.durationString = nil
        self.state = state
        self.accessibilityLabel = ""
    }
}
#endif
