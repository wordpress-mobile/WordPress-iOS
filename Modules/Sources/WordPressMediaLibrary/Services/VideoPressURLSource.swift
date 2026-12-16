import Foundation

/// Resolved poster and video URLs for one token-gated VideoPress video.
/// Both URLs are optional because a video record may omit either; any URL
/// present is ready to load with no additional credentials.
public struct VideoPressMediaURLs: Equatable, Sendable {
    public let posterURL: URL?
    public let videoURL: URL?

    public init(posterURL: URL?, videoURL: URL?) {
        self.posterURL = posterURL
        self.videoURL = videoURL
    }
}

/// Site-scoped source of tokenized poster and video URLs for token-gated
/// VideoPress videos. The module passes only the GUID and never handles tokens,
/// site IDs, or VideoPress URL shapes.
public protocol VideoPressURLSource: Sendable {
    /// Returns a valid cached answer immediately without starting a request,
    /// or `nil` when no valid entry is cached.
    @MainActor func cachedURLs(forGUID guid: String) -> VideoPressMediaURLs?

    /// Returns cached URLs if valid, or fetches them from WordPress.com.
    func urls(forGUID guid: String) async throws -> VideoPressMediaURLs
}
