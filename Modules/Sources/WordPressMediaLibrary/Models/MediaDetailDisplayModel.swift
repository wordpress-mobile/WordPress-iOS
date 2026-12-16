import Foundation
import WordPressAPI
import WordPressAPIInternal

/// Snapshot model the V2 detail screen reads and binds to. Built once from
/// a `MediaItem` at detail-VM init, then mutated in place when a per-field
/// save returns its server response.
struct MediaDetailDisplayModel: Equatable, Sendable {
    let id: Int64
    var title: String?
    var caption: String
    var description: String
    var altText: String
    let mimeType: String
    let sourceUrl: String
    let dateGmt: Date
    let slug: String
    let kind: MediaKind
    let headerImageSource: MediaImageSource
    let dimensionsString: String?
    let fileSizeString: String?

    init(media: MediaItem) {
        let kind = MediaKind.from(mimeType: media.mimeType)
        self.id = media.id
        self.title = media.rawTitle
        self.caption = media.rawCaption
        self.description = media.rawDescription
        self.altText = media.altText
        self.mimeType = media.mimeType
        self.sourceUrl = media.sourceUrl
        self.dateGmt = media.dateGmt
        self.slug = media.slug
        self.kind = kind
        self.headerImageSource = MediaImageSource.make(
            kind: kind,
            sourceUrl: media.sourceUrl,
            payload: media.detailsPayload,
            videoPressDetails: media.videoPressDetails,
            posterWidth: MediaPosterURL.headerWidth
        )
        self.dimensionsString = Self.makeDimensionsString(
            kind: kind,
            payload: media.detailsPayload,
            videoPressDetails: media.videoPressDetails
        )
        self.fileSizeString = Self.makeFileSizeString(payload: media.detailsPayload)
    }

    /// Adopts the server's value for one field after a successful save. The
    /// other fields stay at their local values so a concurrent different-
    /// field save can't clobber siblings by returning a stale snapshot.
    mutating func apply(_ field: MediaEditableField, fromServer server: MediaItem) {
        switch field {
        case .title: self.title = server.rawTitle
        case .caption: self.caption = server.rawCaption
        case .description: self.description = server.rawDescription
        case .altText: self.altText = server.altText
        }
    }

    private static func makeDimensionsString(
        kind: MediaKind,
        payload: MediaDetailsPayload?,
        videoPressDetails: VideoPressMediaDetails?
    ) -> String? {
        let dimensions: (width: UInt32, height: UInt32)?
        switch kind {
        case .image:
            if case .image(let imageDetails) = payload {
                dimensions = (imageDetails.width, imageDetails.height)
            } else {
                dimensions = nil
            }
        case .video:
            if let videoPressDetails {
                dimensions = (videoPressDetails.width, videoPressDetails.height)
            } else if case .video(let videoDetails) = payload {
                dimensions = (videoDetails.width, videoDetails.height)
            } else {
                dimensions = nil
            }
        case .audio, .document:
            dimensions = nil
        }
        guard let dimensions, dimensions.width > 0, dimensions.height > 0 else {
            return nil
        }
        return "\(dimensions.width) × \(dimensions.height)"
    }

    private static func makeFileSizeString(payload: MediaDetailsPayload?) -> String? {
        guard let payload else {
            return nil
        }
        // Bound as optional so the File Size row automatically hides when
        // `ImageMediaDetails.fileSize` becomes `UInt64?` in the next wordpress-rs bump.
        let bytes: UInt64? = {
            switch payload {
            case .image(let details): return details.fileSize
            case .video(let details): return details.fileSize
            case .audio(let details): return details.fileSize
            case .document(let details): return details.fileSize
            }
        }()
        guard let bytes else {
            return nil
        }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }
}
