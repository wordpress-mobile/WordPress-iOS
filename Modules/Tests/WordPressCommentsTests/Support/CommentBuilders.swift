import Foundation
import WordPressAPI
import WordPressAPIInternal
@testable import WordPressComments

func makeComment(
    id: Int64 = 1,
    authorName: String = "Author",
    avatar: String? = "https://example.com/avatar.png",
    content: String = "<p>Hello <strong>world</strong></p>",
    post: Int64 = 10,
    status: CommentStatus = .approved,
    date: Date? = Date(timeIntervalSince1970: 1_700_000_000),
    link: String? = nil,
    allowedMethods: [String]? = nil
) -> CommentWithViewContext {
    CommentWithViewContext(
        id: id,
        author: 1,
        authorName: authorName,
        authorUrl: "",
        content: CommentContentWithViewContext(rendered: content),
        date: WpDateString(value: "2023-11-14T22:13:20"),
        dateGmt: date,
        link: link ?? "https://example.com/?p=\(post)#comment-\(id)",
        parent: 0,
        post: post,
        status: status,
        commentType: .comment,
        authorAvatarUrls: avatar.map { [.size96: $0] } ?? [:],
        additionalFields: makeAdditionalFields(allowedMethods: allowedMethods)
    )
}

func makeItem(
    id: Int64 = 1,
    authorName: String = "Author",
    content: String = "<p>Hello <strong>world</strong></p>",
    post: Int64 = 10,
    status: CommentStatus = .approved,
    allowedMethods: [String]? = nil
) -> CommentListItem {
    CommentListItem(
        comment: makeComment(
            id: id,
            authorName: authorName,
            content: content,
            post: post,
            status: status,
            allowedMethods: allowedMethods
        )
    )
}

/// The full method set core sends for a comment the user holds the comment
/// moderation permission for.
let moderatorMethods = ["GET", "POST", "PUT", "PATCH", "DELETE"]

/// Additional fields carrying a `_links.self` entry whose target hints allow
/// `allowedMethods`; empty fields when nil (WordPress older than 6.7).
func makeAdditionalFields(allowedMethods: [String]?) -> WpAdditionalFields {
    guard let allowedMethods else { return WpAdditionalFields() }
    let links: [String: Any] = [
        "self": [["href": "https://example.com/wp-json/wp/v2/comments/1", "targetHints": ["allow": allowedMethods]]]
    ]
    let data = try! JSONSerialization.data(withJSONObject: ["_links": links])
    return try! WpAdditionalFields.fromJsonString(json: String(decoding: data, as: UTF8.self))
}

extension CommentWithViewContext {
    static func detailBuilder(
        id: Int64 = 1,
        authorName: String = "Author",
        authorUrl: String = "",
        avatar: String? = "https://example.com/avatar.png",
        content: String = "<p>Hello <strong>world</strong></p>",
        post: Int64 = 10,
        parent: Int64 = 0,
        status: CommentStatus = .approved,
        date: Date? = Date(timeIntervalSince1970: 1_700_000_000),
        allowedMethods: [String]? = nil
    ) -> CommentWithViewContext {
        CommentWithViewContext(
            id: id,
            author: 1,
            authorName: authorName,
            authorUrl: authorUrl,
            content: CommentContentWithViewContext(rendered: content),
            date: WpDateString(value: "2023-11-14T22:13:20"),
            dateGmt: date,
            link: "https://example.com/?p=\(post)#comment-\(id)",
            parent: parent,
            post: post,
            status: status,
            commentType: .comment,
            authorAvatarUrls: avatar.map { [.size96: $0] } ?? [:],
            additionalFields: makeAdditionalFields(allowedMethods: allowedMethods)
        )
    }
}

extension CommentWithEditContext {
    static func editDetailBuilder(
        id: Int64 = 1,
        authorName: String = "Author",
        authorUrl: String = "",
        email: String = "author@example.com",
        ip: String = "",
        avatar: String? = "https://example.com/avatar.png",
        content: String = "<p>Hello <strong>world</strong></p>",
        post: Int64 = 10,
        parent: Int64 = 0,
        status: CommentStatus = .approved,
        date: Date? = Date(timeIntervalSince1970: 1_700_000_000),
        allowedMethods: [String]? = nil
    ) -> CommentWithEditContext {
        CommentWithEditContext(
            id: id,
            author: 1,
            authorEmail: email,
            authorIp: ip,
            authorName: authorName,
            authorUrl: authorUrl,
            authorUserAgent: "",
            content: CommentContentWithEditContext(raw: content, rendered: content),
            date: WpDateString(value: "2023-11-14T22:13:20"),
            dateGmt: date,
            link: "https://example.com/?p=\(post)#comment-\(id)",
            parent: parent,
            post: post,
            status: status,
            commentType: .comment,
            authorAvatarUrls: avatar.map { [.size96: $0] } ?? [:],
            additionalFields: makeAdditionalFields(allowedMethods: allowedMethods)
        )
    }
}
