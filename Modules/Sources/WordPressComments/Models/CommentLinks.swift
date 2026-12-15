import Foundation
import WordPressAPI

/// The HAL `_links` object core attaches to every comment. wordpress-rs has no
/// typed field for it and passes it through untyped in the comment's
/// additional fields. Parsing never fails: a missing or malformed relation
/// reads as absent.
///
/// Responses to requests that ask for chosen fields only (`_fields`) drop
/// `_links`, so don't read links from them.
struct CommentLinks: Equatable, Sendable {
    struct Link: Equatable, Sendable {
        let href: String?
        /// `targetHints.allow`: the methods the signed-in user may send to
        /// `href`. Nil when absent or not a list of strings.
        let allowedMethods: [String]?
    }

    private let relations: [String: [Link]]

    init(additionalFields: WpAdditionalFields) {
        self.init(json: additionalFields.objectValueForKey(key: "_links"))
    }

    init(json: [String: JsonValue]?) {
        relations = (json ?? [:])
            .compactMapValues { value in
                guard case .array(let entries) = value else { return nil }
                return entries.compactMap(Link.init(json:))
            }
    }

    /// The links for `relation` (for example `self` or `up`), in server order.
    func links(_ relation: String) -> [Link] {
        relations[relation] ?? []
    }

    /// The comment moderation permission from the `self` link's target hints.
    /// WordPress older than 6.7 sends no hints, and the WordPress.com Simple
    /// single-comment response omits them; both give `.unknown`.
    var moderationPermission: CommentModerationPermission {
        CommentModerationPermission(allowedMethods: links("self").first?.allowedMethods)
    }
}

private extension CommentLinks.Link {
    init?(json: JsonValue) {
        guard case .object(let object) = json else { return nil }
        if case .string(let href) = object["href"] {
            self.href = href
        } else {
            self.href = nil
        }
        allowedMethods = Self.allowedMethods(in: object["targetHints"])
    }

    static func allowedMethods(in targetHints: JsonValue?) -> [String]? {
        guard case .object(let hints) = targetHints, case .array(let values) = hints["allow"] else { return nil }
        var methods: [String] = []
        for value in values {
            guard case .string(let method) = value else { return nil }
            methods.append(method)
        }
        return methods
    }
}
