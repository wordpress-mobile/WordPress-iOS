import Foundation
import Testing
import WordPressAPI
@testable import WordPressComments

struct CommentModerationPermissionTests {
    /// One table for both sources: `targetHints.allow` and the `Allow` header
    /// carry the same list of methods.
    static let methodCases: [(methods: [String]?, expected: CommentModerationPermission)] = [
        (["GET", "POST", "PUT", "PATCH", "DELETE"], .held),
        (["GET"], .notHeld),
        (["POST", "PUT", "PATCH", "DELETE"], .held),
        (["PATCH"], .held),
        (["DELETE"], .notHeld),
        (["get", "post"], .held),
        // A raw header value lists several methods in one entry.
        (["GET, POST, PUT, PATCH, DELETE"], .held),
        (["GET, HEAD"], .notHeld),
        ([], .unknown),
        ([" "], .unknown),
        (nil, .unknown)
    ]

    @Test(arguments: methodCases)
    func allowedMethods(_ testCase: (methods: [String]?, expected: CommentModerationPermission)) {
        #expect(CommentModerationPermission(allowedMethods: testCase.methods) == testCase.expected)
    }

    @Test(arguments: methodCases)
    func targetHints(_ testCase: (methods: [String]?, expected: CommentModerationPermission)) {
        let links = CommentLinks(json: [
            "self": .array([
                .object([
                    "href": .string("https://example.com/wp-json/wp/v2/comments/1"),
                    "targetHints": .object(["allow": .array((testCase.methods ?? []).map(JsonValue.string))])
                ])
            ])
        ])
        #expect(links.moderationPermission == testCase.expected)
    }

    static let malformedLinks: [(name: String, json: [String: JsonValue]?)] = [
        ("no _links", nil),
        ("no self", ["up": .array([.object(["href": .string("https://example.com/wp-json/wp/v2/posts/1")])])]),
        ("self not an array", ["self": .object(["href": .string("https://example.com")])]),
        ("self empty", ["self": .array([])]),
        ("self entry not an object", ["self": .array([.string("https://example.com")])]),
        ("no targetHints", ["self": .array([.object(["href": .string("https://example.com")])])]),
        ("targetHints not an object", ["self": .array([.object(["targetHints": .array([])])])]),
        ("no allow", ["self": .array([.object(["targetHints": .object([:])])])]),
        ("allow not an array", ["self": .array([.object(["targetHints": .object(["allow": .string("GET, POST")])])])]),
        (
            "allow with a non-string entry",
            ["self": .array([.object(["targetHints": .object(["allow": .array([.string("POST"), .int(1)])])])])]
        )
    ]

    @Test(arguments: malformedLinks)
    func malformedLinksGiveUnknown(_ testCase: (name: String, json: [String: JsonValue]?)) {
        #expect(CommentLinks(json: testCase.json).moderationPermission == .unknown)
    }

    @Test func readsFirstSelfLinkAndKeepsHref() {
        let links = CommentLinks(json: [
            "self": .array([
                .object([
                    "href": .string("https://example.com/wp-json/wp/v2/comments/1"),
                    "targetHints": .object(["allow": .array([.string("GET")])])
                ]),
                .object(["targetHints": .object(["allow": .array([.string("POST")])])])
            ])
        ])
        #expect(links.moderationPermission == .notHeld)
        #expect(links.links("self").first?.href == "https://example.com/wp-json/wp/v2/comments/1")
        #expect(links.links("up").isEmpty)
    }

    static let postRoutes: [(href: String, route: PostEndpointType?)] = [
        ("https://example.org/blog/wp-json/wp/v2/posts/7", .posts),
        ("https://example.org/wp-json/wp/v2/pages/7", .pages),
        ("https://example.org/wp-json/wp/v2/projects/7", .custom("projects")),
        ("https://public-api.wordpress.com/wp/v2/sites/42/jetpack-portfolio/7", .custom("jetpack-portfolio")),
        ("https://example.org/wp-json/shop/v2/products/7", nil),
        ("https://example.org/wp-json/wp/v2/posts/8", nil),
        ("https://example.org/wp-json/wp/v2/posts/seven", nil),
        ("https://example.org/wp-json/wp/v2/posts/7/revisions/7", nil),
        ("https://example.org/wp/v2/sites//posts/7", nil),
        ("https://example.org/wp/v2/a%2Fb/7", nil),
        ("invalid", nil)
    ]

    @Test(arguments: postRoutes)
    func postRoute(_ testCase: (href: String, route: PostEndpointType?)) {
        let links = CommentLinks(json: ["up": .array([.object(["href": .string(testCase.href)])])])
        #expect(links.postRoute(for: 7) == testCase.route)
    }

    static let plainPermalinkRoutes: [(href: String, route: PostEndpointType?)] = [
        ("https://site/index.php?rest_route=/wp/v2/book/12", .custom("book")),
        ("https://site/?rest_route=%2Fwp%2Fv2%2Fbook%2F12", .custom("book")),
        ("https://site/?rest_route=/wp/v2/posts/12", .posts),
        ("https://site/?other=1&rest_route=/wp/v2/pages/12", .pages),
        ("https://site/wp-json/wp/v2/posts/12?rest_route=/wp/v2/pages/12", .posts),
        ("https://site/?rest_route=/wp/v2/book/12&rest_route=/wp/v2/book/12", nil),
        ("https://site/?rest_route=/shop/v2/book/12", nil),
        ("https://site/?rest_route=/wp/v2/book/13", nil),
        ("https://site/?rest_route=/wp/v2/sites/42/book/12", nil),
        ("https://site/?rest_route=/wp/v2/book/12/", nil),
        ("https://site/?rest_route=wp/v2/book/12", nil),
        ("https://site/?rest_route=/wp/v2//12", nil),
        ("https://site/?rest_route=/wp/v2/%2E/12", nil),
        ("https://site/?rest_route=/wp/v2/../12", nil),
        ("https://site/?rest_route=/wp/v2/a%2Fb/12", nil),
        ("ftp://site/?rest_route=/wp/v2/book/12", nil),
        ("https:///?rest_route=/wp/v2/book/12", nil)
    ]

    @Test(arguments: plainPermalinkRoutes)
    func plainPermalinkPostRoute(_ testCase: (href: String, route: PostEndpointType?)) {
        let links = CommentLinks(json: ["up": .array([.object(["href": .string(testCase.href)])])])
        #expect(links.postRoute(for: 12) == testCase.route)
    }

    @Test func missingOrMalformedFirstUpLinkHasNoPostRoute() {
        let valid: JsonValue = .object(["href": .string("https://example.org/wp/v2/posts/7")])
        for up: JsonValue? in [
            nil, .object([:]), .array([]), .array([.object(["href": .int(7)])]), .array([.int(0), valid])
        ] {
            let links = CommentLinks(json: up.map { ["up": $0] })
            #expect(links.postRoute(for: 7) == nil)
        }
    }

    @Test func readsLinksFromAdditionalFields() {
        let fields = makeAdditionalFields(allowedMethods: moderatorMethods)
        #expect(CommentLinks(additionalFields: fields).moderationPermission == .held)
        #expect(CommentLinks(additionalFields: WpAdditionalFields()).moderationPermission == .unknown)
    }

    @Test func rowCarriesTargetHintsPermission() {
        #expect(makeItem(allowedMethods: moderatorMethods).permission == .held)
        #expect(makeItem(allowedMethods: ["GET"]).permission == .notHeld)
        #expect(makeItem().permission == .unknown)
    }

    @Test func detailPrefersAllowHeaderOverTargetHints() {
        #expect(makeDetail(allowedMethods: moderatorMethods, allowHeader: ["GET"]).permission == .notHeld)
        #expect(makeDetail(allowedMethods: ["GET"], allowHeader: moderatorMethods).permission == .held)
        #expect(makeDetail(allowedMethods: ["GET"]).permission == .notHeld)
        #expect(makeDetail(allowHeader: moderatorMethods).permission == .held)
        #expect(makeDetail().permission == .unknown)
    }

    @Test func resolvedRowPermissionFallsBackToSiteModerator() {
        let hinted = makeItem(allowedMethods: ["GET"])
        #expect(hinted.moderationPermission(isSiteModerator: true) == .notHeld)

        let unhinted = makeItem()
        #expect(unhinted.moderationPermission(isSiteModerator: true) == .held)
        #expect(unhinted.moderationPermission(isSiteModerator: false) == .notHeld)
        // Still loading.
        #expect(unhinted.moderationPermission(isSiteModerator: nil) == .notHeld)
    }
}
