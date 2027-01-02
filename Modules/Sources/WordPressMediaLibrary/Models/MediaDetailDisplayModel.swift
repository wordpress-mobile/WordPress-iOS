import Foundation
import WordPressAPI
import WordPressAPIInternal

/// Snapshot model the V2 detail screen reads and binds to. Built once from
/// a view-context `MediaItem` at detail-VM init, then updated with fetched
/// edit-context `MediaRawText` and per-field save responses.
struct MediaDetailDisplayModel: Equatable, Sendable {
    let id: Int64
    let renderedTitlePlainText: String
    let renderedCaptionPlainText: String
    let renderedDescriptionPlainText: String
    let renderedAltText: String
    private(set) var rawText: MediaRawText?
    let mimeType: String
    let sourceUrl: String
    let dateGmt: Date
    let slug: String
    let kind: MediaKind
    let headerImageSource: MediaImageSource
    let dimensionsString: String?
    let fileSizeString: String?

    init(media: MediaItem, requiresOriginalImageFiles: Bool = false) {
        let kind = MediaKind.from(mimeType: media.mimeType)
        let titlePlainText = MediaPlainText.from(media.renderedTitle)
        let descriptionPlainText = MediaPlainText.from(media.renderedDescription)
        let captionPlainText: String
        if kind == .image {
            let plainCaption = MediaPlainText.from(media.renderedCaption)
            captionPlainText =
                Self.isCaptionDerivedFromDescription(
                    caption: plainCaption,
                    description: descriptionPlainText
                ) ? "" : plainCaption
        } else {
            captionPlainText = ""
        }

        self.id = media.id
        self.renderedTitlePlainText = titlePlainText
        self.renderedCaptionPlainText = captionPlainText
        self.renderedDescriptionPlainText = descriptionPlainText
        self.renderedAltText = media.altText
        self.rawText = nil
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
            jetpackVideoPress: media.jetpackVideoPress,
            posterWidth: MediaPosterURL.headerWidth,
            requiresOriginalImageFiles: requiresOriginalImageFiles,
            originalImageDecodeSize: MediaImageSource.headerOriginalDecodeSize
        )
        self.dimensionsString = Self.makeDimensionsString(
            kind: kind,
            payload: media.detailsPayload,
            videoPressDetails: media.videoPressDetails
        )
        self.fileSizeString = Self.makeFileSizeString(payload: media.detailsPayload)
    }

    /// Plain text for a detail row (except alt text, which is stored and
    /// displayed verbatim). Reads from `rawText` once fetched, otherwise from
    /// the view-context rendered text.
    func rowValue(for field: MediaEditableField) -> String {
        if let rawText {
            return Self.rowText(rawText.value(for: field), for: field)
        }
        switch field {
        case .title: return renderedTitlePlainText
        case .caption: return renderedCaptionPlainText
        case .description: return renderedDescriptionPlainText
        case .altText: return renderedAltText
        }
    }

    /// Row text for an editor value: plain text, except alt text, which is
    /// stored and displayed verbatim.
    static func rowText(_ value: String, for field: MediaEditableField) -> String {
        field == .altText ? value : MediaPlainText.from(value)
    }

    /// Unprocessed server value for the field editor, or nil until edit-context
    /// text has arrived.
    func rawValue(for field: MediaEditableField) -> String? {
        rawText?.value(for: field)
    }

    mutating func applyFetchedRawText(_ fetched: MediaRawText) {
        rawText = fetched
    }

    /// Adopts the server's value for one field after a successful save. The
    /// other fields stay at their local values so a concurrent different-
    /// field save can't clobber siblings by returning a stale snapshot.
    mutating func apply(_ field: MediaEditableField, fromServer server: MediaRawText) {
        var current = rawText ?? server
        switch field {
        case .title: current.rawTitle = server.rawTitle
        case .caption: current.rawCaption = server.rawCaption
        case .description: current.rawDescription = server.rawDescription
        case .altText: current.altText = server.altText
        }
        rawText = current
    }

    /// WordPress synthesizes an image's rendered caption (excerpt) from its
    /// description when the raw caption is empty, truncating at 55 words/chars
    /// and appending ` [&hellip;]`. Suppressing that synthesized caption keeps
    /// the Caption row from flashing the description before the edit-context
    /// fetch lands (or keeping it for an Author who gets 403).
    private static func isCaptionDerivedFromDescription(caption: String, description: String) -> Bool {
        let normalizedDescription = collapseWhitespace(description)
        guard !normalizedDescription.isEmpty else { return false }
        let normalizedCaption = collapseWhitespace(caption)
        if normalizedCaption == normalizedDescription {
            return true
        }
        let ellipsisSuffix = "[…]"
        guard normalizedCaption.hasSuffix(ellipsisSuffix) else { return false }
        let prefix =
            normalizedCaption
            .dropLast(ellipsisSuffix.count)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty else { return false }
        return normalizedDescription.hasPrefix(prefix)
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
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
        // Pre-WordPress 6.0 images omit `filesize` from `media_details`; hide
        // the File Size row rather than showing "0 bytes" when absent.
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
