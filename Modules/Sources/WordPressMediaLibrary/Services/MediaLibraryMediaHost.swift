import AsyncImageKit

/// Site-scoped media host for the Media Library module. Adds credentials to
/// requests for the site's media files and reports whether images must load
/// from their original file (for example on a private Atomic site, where
/// sized variants return 404).
public protocol MediaLibraryMediaHost: MediaHostProtocol {
    @MainActor var requiresOriginalImageFiles: Bool { get }
}
