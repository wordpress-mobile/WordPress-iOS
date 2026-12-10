import Foundation
import WordPressAPI
import WordPressShared

public enum CommentModerationStatus: Equatable, Sendable {
    case pending
    case approved
    case spam
    case trash
    case other(String)
}

/// Value type consumed by the list UI, mapped once from the wordpress-rs
/// response type so views and tests never depend on uniffi types. Mapping is
/// also where wordpress-rs's empty-string-instead-of-nil quirk is normalized.
struct CommentListItem: Identifiable, Equatable, Sendable {
    typealias Status = CommentModerationStatus

    let id: Int64
    let authorName: String
    let avatarURL: URL?
    let post: CommentPost
    var postID: Int64 { post.id }
    var snippet: String
    let date: Date?
    var status: Status
    /// The comment's permalink; nil when the server sends none.
    let link: URL?
    /// The comment moderation permission the server sent with the row, or
    /// `.unknown` when it sent none (WordPress older than 6.7). Read
    /// `moderationPermission(isSiteModerator:)` for the resolved value.
    let permission: CommentModerationPermission

    init(
        id: Int64,
        authorName: String,
        avatarURL: URL?,
        postID: Int64,
        postRoute: PostEndpointType? = nil,
        snippet: String,
        date: Date?,
        status: Status,
        link: URL?,
        permission: CommentModerationPermission = .unknown
    ) {
        self.id = id
        self.authorName = authorName
        self.avatarURL = avatarURL
        self.post = CommentPost(id: postID, route: postRoute)
        self.snippet = snippet
        self.date = date
        self.status = status
        self.link = link
        self.permission = permission
    }

    init(comment: CommentWithViewContext) {
        id = comment.id
        authorName = comment.authorName.nonEmptyString() ?? Strings.anonymousAuthor
        avatarURL = comment.authorAvatarUrls?.avatarURL
        let links = CommentLinks(additionalFields: comment.additionalFields)
        post = CommentPost(id: comment.post, route: links.postRoute(for: comment.post))
        snippet = Self.snippet(fromHTML: comment.content.rendered)
        date = comment.dateGmt
        status = Status(comment.status)
        link = comment.link.nonEmptyString().flatMap { URL(string: $0) }
        permission = links.moderationPermission
    }

    /// Row-shaped projection of a fetched detail (parent preview strip,
    /// created reply rows), so the snippet rule stays in one place.
    init(detail: CommentDetail) {
        self.init(
            id: detail.id,
            authorName: detail.authorName,
            avatarURL: detail.avatarURL,
            postID: detail.postID,
            postRoute: detail.post.route,
            snippet: Self.snippet(fromHTML: detail.contentHTML),
            date: detail.date,
            status: detail.status,
            link: detail.link,
            permission: detail.permission
        )
    }

    /// The row's resolved comment moderation permission, the one value Review
    /// Pending and row actions read: the row's own permission, else the site
    /// moderator value. A row without a hint counts as not held while that
    /// value is still loading.
    func moderationPermission(isSiteModerator: Bool?) -> CommentModerationPermission {
        permission.or(CommentModerationPermission(isSiteModerator: isSiteModerator))
    }

    /// Single-line plain-text preview of comment HTML.
    static func snippet(fromHTML html: String) -> String {
        html.makePlainText().replacingOccurrences(of: "\n", with: " ")
    }
}

extension Dictionary where Key == UserAvatarSize, Value == String? {
    /// The 96pt avatar URL. The subscript yields a double optional (missing
    /// key vs. a stored nil); flatten it before building the URL.
    var avatarURL: URL? {
        self[.size96].flatMap { $0 }.flatMap(URL.init(string:))
    }
}

extension CommentModerationStatus {
    init(_ status: CommentStatus) {
        switch status {
        case .hold: self = .pending
        case .approved: self = .approved
        case .spam: self = .spam
        case .trash: self = .trash
        case .custom(let raw): self = .other(raw)
        }
    }
}
