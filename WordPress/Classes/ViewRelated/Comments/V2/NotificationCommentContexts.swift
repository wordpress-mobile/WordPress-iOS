import BuildSettingsKit
import CoreData
import SwiftUI
import UIKit
import WordPressComments
import WordPressCore
import WordPressData

/// Owned by the Notifications screen so paging shares in-flight mutations.
@MainActor
final class NotificationCommentContexts {
    static var isEnabled: Bool {
        BuildSettings.current.brand == .jetpack && FeatureFlag.commentsV2.enabled
    }

    private let contexts = NotificationCommentContextCache<CommentDetailSiteContext>()

    func destination(
        for note: WordPressData.Notification,
        in context: NSManagedObjectContext
    ) -> CommentNotificationRouting.Destination<Blog> {
        CommentNotificationRouting.route(
            isEnabled: Self.isEnabled,
            kind: note.kind,
            siteID: note.metaSiteID?.int64Value,
            postID: note.metaPostID?.int64Value,
            commentID: note.metaCommentID?.int64Value,
            url: note.resourceURL,
            sites: sites(in: context),
            dependenciesAvailable: { siteContext(for: $0) != nil }
        )
    }

    private func sites(in context: NSManagedObjectContext) -> [CommentNotificationRouting.Site<Blog>] {
        context.allObjects(ofType: Blog.self)
            .compactMap { blog in
                guard let siteID = blog.dotComID?.int64Value else { return nil }
                return .init(id: blog, siteID: siteID, hasAccount: blog.account != nil)
            }
    }

    func makeViewController(
        for blog: Blog,
        commentID: Int64,
        onChange: @escaping @MainActor (CommentDetailChange) -> Void,
        onLikeChanged: @escaping @MainActor () -> Void,
        viewOnWeb: (@MainActor () -> Void)?,
        hostBarContent: AnyView?
    ) -> UIViewController? {
        siteContext(for: blog)?
            .makeViewController(
                commentID: commentID,
                likeService: CommentsRouting.likeService(for: blog)
                    .map {
                        NotificationCommentLikeService(service: $0, onChange: onLikeChanged)
                    },
                onChange: onChange,
                viewOnWeb: viewOnWeb,
                hostBarContent: hostBarContent
            )
    }

    private func siteContext(for blog: Blog) -> CommentDetailSiteContext? {
        contexts.value(for: blog) { site, draftStore in
            CommentDetailSiteContext(
                client: WordPressClientFactory.shared.instance(for: site),
                likeService: CommentsRouting.likeService(for: blog),
                makeContentRenderer: { CommentsWebContentRendererAdapter() },
                tracker: CommentsTrackerAdapter(
                    blogProperties: blog.analyticsProperties,
                    detailSource: "notifications"
                ),
                noticePresenter: NoticePresenterAdapter(),
                draftStore: draftStore,
                openURL: CommentsRouting.openURL
            )
        }
    }
}

/// Resolves current credentials before reusing a value tied to a transport.
@MainActor
final class NotificationCommentContextCache<Value> {
    private struct Entry {
        let transport: WordPressSite.Transport
        let value: Value
    }

    private var entries: [NSManagedObjectID: Entry] = [:]

    func value(
        for blog: Blog,
        make: (WordPressSite, UserDefaultsCommentDraftStore) -> Value
    ) -> Value? {
        guard let dependencies = CommentsRouting.makeSiteDependencies(for: blog) else {
            entries[blog.objectID] = nil
            return nil
        }
        if let cached = entries[blog.objectID], cached.transport == dependencies.site.transport {
            return cached.value
        }
        let value = make(dependencies.site, dependencies.draftStore)
        entries[blog.objectID] = Entry(transport: dependencies.site.transport, value: value)
        return value
    }
}

@MainActor
struct NotificationCommentLikeService: CommentLikeService {
    let service: any CommentLikeService
    let onChange: @MainActor () -> Void

    func isLiked(commentID: Int64) async throws -> Bool {
        try await service.isLiked(commentID: commentID)
    }

    func like(commentID: Int64) async throws -> Bool {
        let result = try await service.like(commentID: commentID)
        onChange()
        return result
    }

    func unlike(commentID: Int64) async throws -> Bool {
        let result = try await service.unlike(commentID: commentID)
        onChange()
        return result
    }
}
