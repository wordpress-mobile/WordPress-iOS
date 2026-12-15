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
