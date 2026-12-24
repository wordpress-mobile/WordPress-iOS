import AsyncImageKit
import AVFoundation
import Foundation
import WordPressData
import WordPressMediaLibrary

/// App-side `MediaLibraryMediaHost` that resolves `Blog` on each call from its
/// `TaggedManagedObjectID`, so a refreshed account token takes effect on the
/// next request without rebuilding the Media screen.
final class MediaLibraryMediaHostAdapter: MediaLibraryMediaHost, @unchecked Sendable {
    enum Error: Swift.Error {
        case blogNotFound
    }

    private let blogID: TaggedManagedObjectID<Blog>
    private let coreDataStack: CoreDataStack

    @MainActor
    init(blog: Blog, coreDataStack: CoreDataStack = ContextManager.shared) {
        self.blogID = TaggedManagedObjectID(blog)
        self.coreDataStack = coreDataStack
    }

    @MainActor
    var requiresOriginalImageFiles: Bool {
        guard let host = try? currentMediaHost() else {
            return false
        }
        if case .privateAtomicWPComSite = host {
            return true
        }
        return false
    }

    @MainActor
    func authenticatedRequest(for url: URL) async throws -> URLRequest {
        let host = try currentMediaHost()
        return try await host.authenticatedRequest(for: url)
    }

    @MainActor
    func authenticatedAsset(for url: URL) async throws -> AVURLAsset {
        let host = try currentMediaHost()
        return try await host.authenticatedAsset(for: url)
    }

    @MainActor
    private func currentMediaHost() throws -> MediaHost {
        guard
            let blog = try? coreDataStack.mainContext.existingObject(with: blogID),
            !blog.isDeleted
        else {
            throw Error.blogNotFound
        }
        return MediaHost(blog)
    }
}
