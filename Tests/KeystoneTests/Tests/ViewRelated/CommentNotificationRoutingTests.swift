import FormattableContentKit
import Foundation
import Testing
@testable import WordPress

struct CommentNotificationRoutingTests {
    private typealias Site = CommentNotificationRouting.Site<Int>
    private typealias Destination = CommentNotificationRouting.Destination<Int>
    private let url = URL(string: "https://example.com/comment")!

    private func route(
        enabled: Bool = true,
        kind: NotificationKind = .comment,
        postID: Int64? = 20,
        commentID: Int64? = 30,
        hasURL: Bool = true,
        sites: [Site] = [],
        dependenciesAvailable: (Int) -> Bool = { _ in true }
    ) -> Destination {
        CommentNotificationRouting.route(
            isEnabled: enabled,
            kind: kind,
            siteID: 10,
            postID: postID,
            commentID: commentID,
            url: hasURL ? url : nil,
            sites: sites,
            dependenciesAvailable: dependenciesAvailable
        )
    }

    @Test func disabledFlagKeepsLegacy() {
        #expect(route(enabled: false) == .legacy)
    }

    @Test func otherKindsKeepTheirRoutes() {
        #expect(route(kind: .commentLike) == .unchanged)
    }

    @Test func matchingSiteOpensIncomingComment() {
        let sites = [Site(id: 1, siteID: 10, hasAccount: false)]
        #expect(route(sites: sites) == .detail(site: 1, commentID: 30))
    }

    @Test func accountSiteWinsDuplicateMatch() {
        let sites = [
            Site(id: 1, siteID: 10, hasAccount: false),
            Site(id: 2, siteID: 10, hasAccount: true)
        ]
        #expect(route(sites: sites) == .detail(site: 2, commentID: 30))
    }

    @Test(arguments: [false, true])
    func unavailableDependenciesUseReaderOrWebFallback(hasAccount: Bool) {
        let sites = [Site(id: 1, siteID: 10, hasAccount: hasAccount)]
        func destination(postID: Int64? = 20, commentID: Int64? = 30, hasURL: Bool = true) -> Destination {
            route(
                postID: postID,
                commentID: commentID,
                hasURL: hasURL,
                sites: sites,
                dependenciesAvailable: { _ in false }
            )
        }
        #expect(destination() == .reader(siteID: 10, postID: 20, commentID: 30))
        #expect(destination(hasURL: false) == .reader(siteID: 10, postID: 20, commentID: 30))
        #expect(destination(postID: nil) == .web(url))
        #expect(destination(commentID: nil) == .web(url))
        #expect(destination(postID: nil, hasURL: false) == .none)
        #expect(destination(commentID: nil, hasURL: false) == .none)
    }

    @Test func unavailableAccountSiteDoesNotTryAnotherMatchingBlog() {
        let sites = [
            Site(id: 1, siteID: 10, hasAccount: false),
            Site(id: 2, siteID: 10, hasAccount: true)
        ]
        var checked: [Int] = []
        let destination = route(sites: sites) { id in
            checked.append(id)
            return id == 1
        }
        #expect(checked == [2])
        #expect(destination == .reader(siteID: 10, postID: 20, commentID: 30))
    }

    @Test func unmatchedSiteOpensReader() {
        #expect(route() == .reader(siteID: 10, postID: 20, commentID: 30))
    }

    @Test func missingReaderIdentifiersOpenWeb() {
        #expect(route(postID: nil) == .web(url))
        #expect(route(commentID: nil) == .web(url))
        #expect(route(postID: nil, hasURL: false) == .none)
        #expect(route(commentID: nil, hasURL: false) == .none)
    }

    @Test func matchingSiteWithoutCommentOpensWeb() {
        let sites = [Site(id: 1, siteID: 10, hasAccount: true)]
        #expect(route(commentID: nil, sites: sites) == .web(url))
        #expect(route(commentID: nil, hasURL: false, sites: sites) == .none)
    }

    @Test func routesWithoutDetailDoNotResolveSites() {
        var resolutions = 0
        func sites() -> [Site] {
            resolutions += 1
            return []
        }
        let disabled: Destination = CommentNotificationRouting.route(
            isEnabled: false,
            kind: .comment,
            siteID: 10,
            postID: 20,
            commentID: 30,
            url: url,
            sites: sites(),
            dependenciesAvailable: { _ in true }
        )
        let otherKind: Destination = CommentNotificationRouting.route(
            isEnabled: true,
            kind: .commentLike,
            siteID: 10,
            postID: 20,
            commentID: 30,
            url: url,
            sites: sites(),
            dependenciesAvailable: { _ in true }
        )
        let missingComment: Destination = CommentNotificationRouting.route(
            isEnabled: true,
            kind: .comment,
            siteID: 10,
            postID: 20,
            commentID: nil,
            url: url,
            sites: sites(),
            dependenciesAvailable: { _ in true }
        )
        #expect(disabled == .legacy)
        #expect(otherKind == .unchanged)
        #expect(missingComment == .web(url))
        #expect(resolutions == 0)
    }
}
