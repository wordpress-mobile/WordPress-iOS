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

    private let relations: [String: JsonValue]

    init(additionalFields: WpAdditionalFields) {
        self.init(json: additionalFields.objectValueForKey(key: "_links"))
    }

    init(json: [String: JsonValue]?) {
        relations = json ?? [:]
    }

    /// The links for `relation` (for example `self` or `up`), in server order.
    func links(_ relation: String) -> [Link] {
        guard case .array(let entries) = relations[relation] else { return [] }
        return entries.compactMap(Link.init(json:))
    }

    /// Core and the WordPress.com proxy put the REST base immediately before the post ID.
    func postRoute(for postID: Int64) -> PostEndpointType? {
        guard postID > 0, case .array(let entries) = relations["up"],
            let first = entries.first,
            let href = Link(json: first)?.href,
            let url = URLComponents(string: href),
            ["http", "https"].contains(url.scheme?.lowercased()),
            url.host?.isEmpty == false
        else { return nil }

        let id = Substring(String(postID))
        if let route = Self.pathRoute(url.percentEncodedPath, id: id) {
            return route
        }

        // With plain permalinks, core puts the direct route in one query item.
        let items = url.queryItems?.filter { $0.name == "rest_route" }
        guard items?.count == 1, let value = items?.first?.value else { return nil }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 5, parts.prefix(3) == ["", "wp", "v2"], parts.last == id else { return nil }
        return Self.endpoint(for: String(parts[3]))
    }

    private static func pathRoute(_ encodedPath: String, id: Substring) -> PostEndpointType? {
        let path = encodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard path.last == id, let base = path.dropLast().last?.removingPercentEncoding else { return nil }
        let namespace = path.dropLast(2)
        let direct = namespace.suffix(2) == ["wp", "v2"]
        let proxied = namespace.dropLast().suffix(3) == ["wp", "v2", "sites"] && namespace.last?.isEmpty == false
        guard direct || proxied else { return nil }
        return endpoint(for: base)
    }

    private static func endpoint(for base: String) -> PostEndpointType? {
        guard !base.isEmpty, !base.contains("/"), base != ".", base != ".." else { return nil }
        switch base {
        case "posts": return .posts
        case "pages": return .pages
        default: return .custom(base)
        }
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
