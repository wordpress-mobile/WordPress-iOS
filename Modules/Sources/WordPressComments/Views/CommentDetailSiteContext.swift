import Combine
import SwiftUI
import UIKit
import WordPressCore

/// A confirmed server change to the comment opened by the host.
public enum CommentDetailChange: Equatable, Sendable {
    case statusChanged(to: CommentModerationStatus)
    case deleted
    case replyCreated
    case contentChanged
}

/// Retain one context per site while paging between notifications.
@MainActor
public final class CommentDetailSiteContext {
    private let context: CommentDetailContext

    public init(
        client: WordPressClient,
        likeService: (any CommentLikeService)? = nil,
        makeContentRenderer: @escaping @MainActor () -> any CommentContentRendering,
        tracker: any CommentsTracker,
        noticePresenter: any NoticePresenting,
        draftStore: any CommentDraftStoring,
        openURL: @escaping @MainActor (URL) -> Void
    ) {
        context = CommentDetailContext(
            client: client,
            likeService: likeService,
            makeContentRenderer: makeContentRenderer,
            tracker: tracker,
            noticePresenter: noticePresenter,
            draftStore: draftStore,
            openURL: openURL
        )
    }

    public func makeView(
        commentID: Int64,
        likeService: (any CommentLikeService)? = nil,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil,
        viewOnWeb: (@MainActor () -> Void)? = nil,
        hostBarContent: AnyView? = nil
    ) -> some View {
        CommentDetailView(
            commentID: commentID,
            seed: nil,
            context: context,
            likeService: likeService,
            isHostManaged: true,
            reservesTabBarSpace: false,
            onChange: onChange,
            viewOnWeb: viewOnWeb,
            hostBarContent: hostBarContent
        )
        .id(commentID)
    }

    public func makeViewController(
        commentID: Int64,
        likeService: (any CommentLikeService)? = nil,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil,
        viewOnWeb: (@MainActor () -> Void)? = nil,
        hostBarContent: AnyView? = nil
    ) -> UIViewController {
        CommentsHostingController.make(
            rootView: makeView(
                commentID: commentID,
                likeService: likeService,
                onChange: onChange,
                viewOnWeb: viewOnWeb,
                hostBarContent: hostBarContent
            ),
            openURL: context.openURL
        )
    }
}

extension CommentDetailChange {
    init(_ event: CommentChangeEvent) {
        self =
            switch event {
            case .statusChanged(_, let status): .statusChanged(to: status)
            case .deleted: .deleted
            case .replyCreated: .replyCreated
            case .contentChanged: .contentChanged
            }
    }
}
