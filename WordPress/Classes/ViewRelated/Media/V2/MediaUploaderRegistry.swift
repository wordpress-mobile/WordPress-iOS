import CoreData
import Foundation
import WordPressCore
import WordPressData
import WordPressMediaLibrary

@MainActor
final class MediaUploaderRegistry {
    static let shared = MediaUploaderRegistry()

    private var uploaders: [TaggedManagedObjectID<Blog>: MediaUploader] = [:]
    private let clientFactory: WordPressClientFactory
    private var deletionObservers: [NSObjectProtocol] = []

    /// Uploader teardown keys off saved Core Data deletions rather than
    /// explicit removal call sites, so every path that deletes a `Blog`
    /// (site deletion, Jetpack disconnect, sync-driven cleanup of dead
    /// blogs, and the account cascade on logout) is covered, whether it
    /// saves on `mainContext` or on a background context that
    /// `mainContext` merges. Blogs that survive (self-hosted sites after a
    /// WordPress.com-only logout) keep their uploaders and any in-flight
    /// work.
    init(
        clientFactory: WordPressClientFactory = .shared,
        mainContext: NSManagedObjectContext = ContextManager.shared.mainContext
    ) {
        self.clientFactory = clientFactory
        // The ObjectIDs notifications list every deleted object, registered
        // in `mainContext` or not. `ObjectsDidChange` lists only registered
        // objects, so it misses a Blog deleted on a background context after
        // `mainContext` released it. `mainContext` posts DidSave for its own
        // saves and DidMergeChanges for the background saves it merges, both
        // on the main thread, so the handler runs without an async gap.
        let handler: @Sendable (Foundation.Notification) -> Void = { [weak self] notification in
            guard let deleted = notification.userInfo?[NSDeletedObjectIDsKey] as? Set<NSManagedObjectID>,
                !deleted.isEmpty
            else {
                return
            }
            MainActor.assumeIsolated {
                self?.tearDownUploaders(forDeletedObjectIDs: deleted)
            }
        }
        deletionObservers = [
            Foundation.Notification.Name.NSManagedObjectContextDidSaveObjectIDs,
            Foundation.Notification.Name.NSManagedObjectContextDidMergeChangesObjectIDs
        ]
        .map { name in
            NotificationCenter.default.addObserver(forName: name, object: mainContext, queue: nil, using: handler)
        }
    }

    deinit {
        for observer in deletionObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func uploader(for blog: Blog) throws -> MediaUploader {
        let id = TaggedManagedObjectID<Blog>(blog)
        // Built here, before any async hop, because the factory reads the
        // Blog on its main managed object context; only the Sendable policy
        // value crosses into the update Task below.
        let policy = MediaUploadPolicyFactory.make(from: blog)
        if let existing = uploaders[id] {
            // MediaSettings (like Remove Location) or refreshed blog options
            // may have changed since this uploader was cached. Push a fresh
            // policy so new enqueues honor them.
            Task { await existing.updatePolicy(policy) }
            return existing
        }

        // Fails early, as before, when the blog can't be represented as a site.
        _ = try WordPressSite(blog: blog)
        let uploader = MediaUploader(
            clientProvider: Self.makeClientProvider(
                blogID: id,
                context: blog.managedObjectContext,
                clientFactory: clientFactory
            ),
            policy: policy
        )
        uploaders[id] = uploader
        return uploader
    }

    /// Looks the client up for each upload instead of capturing one. The
    /// factory replaces a blog's client when its credentials or transport
    /// change (a refreshed token, a new application password), and a
    /// captured client would keep sending the superseded credentials.
    private static func makeClientProvider(
        blogID: TaggedManagedObjectID<Blog>,
        context: NSManagedObjectContext?,
        clientFactory: WordPressClientFactory
    ) -> @Sendable () async throws -> WordPressClient {
        { @MainActor [weak context] in
            guard let context,
                let blog = try? context.existingObject(with: blogID),
                let site = try? WordPressSite(blog: blog)
            else {
                throw MediaUploadClientError.siteUnavailable
            }
            return clientFactory.instance(for: site)
        }
    }

    func hasUploader(blogID: TaggedManagedObjectID<Blog>) -> Bool {
        uploaders[blogID] != nil
    }

    /// Removal call sites should derive the `TaggedManagedObjectID` from
    /// the `Blog` while still on its managed object context, then pass it
    /// here. Capturing the `Blog` itself across the launched `Task`'s
    /// async boundary risks resolving a deleted-or-wrong-context object.
    func tearDown(blogID: TaggedManagedObjectID<Blog>) async {
        guard let uploader = uploaders.removeValue(forKey: blogID) else { return }
        await uploader.tearDown()
    }

    func tearDownAll() async {
        let snapshot = uploaders
        uploaders.removeAll()
        for (_, uploader) in snapshot {
            await uploader.tearDown()
        }
    }

    private func tearDownUploaders(forDeletedObjectIDs objectIDs: Set<NSManagedObjectID>) {
        for key in uploaders.keys where objectIDs.contains(key.objectID) {
            guard let uploader = uploaders.removeValue(forKey: key) else { continue }
            Task { await uploader.tearDown() }
        }
    }
}
