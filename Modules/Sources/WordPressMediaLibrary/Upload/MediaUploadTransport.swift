import Foundation
import WordPressAPI
import WordPressCore

/// Module-internal seam over the wp_mobile-side upload call.
protocol MediaUploadTransport: Sendable {
    func upload(
        params: MediaCreateParams,
        fulfilling progress: Progress
    ) async throws -> MediaWithEditContext
}

/// Thrown by an upload client provider when it can't produce a client for
/// the site, for example because the site was removed or its credentials
/// are missing.
public enum MediaUploadClientError: LocalizedError, Equatable {
    case siteUnavailable

    public var errorDescription: String? {
        switch self {
        case .siteUnavailable: return Strings.uploadErrorSiteUnavailable
        }
    }
}

struct DefaultMediaUploadTransport: MediaUploadTransport {
    /// Called at the start of every upload. A site's client changes when its
    /// credentials or transport change, so a client captured when the
    /// uploader was created can go stale.
    let clientProvider: @Sendable () async throws -> WordPressClient

    init(clientProvider: @escaping @Sendable () async throws -> WordPressClient) {
        self.clientProvider = clientProvider
    }

    func upload(
        params: MediaCreateParams,
        fulfilling progress: Progress
    ) async throws -> MediaWithEditContext {
        let client = try await clientProvider()
        let service = try await client.service
        return try await service.uploadMedia(params: params, fulfilling: progress)
    }
}
