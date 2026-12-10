import FormattableContentKit
import Foundation

/// Resolves notification destinations without reading app state.
enum CommentNotificationRouting {
    struct Site<ID: Hashable> {
        let id: ID
        let siteID: Int64
        let hasAccount: Bool
    }

    enum Destination<ID: Hashable>: Equatable {
        case legacy
        case unchanged
        case detail(site: ID, commentID: Int64)
        case reader(siteID: Int64, postID: Int64, commentID: Int64)
        case web(URL)
        case none
    }

    static func route<ID: Hashable>(
        isEnabled: Bool,
        kind: NotificationKind,
        siteID: Int64?,
        postID: Int64?,
        commentID: Int64?,
        url: URL?,
        sites: @autoclosure () -> [Site<ID>],
        dependenciesAvailable: (ID) -> Bool
    ) -> Destination<ID> {
        guard kind == .comment else { return .unchanged }
        guard isEnabled else { return .legacy }
        guard let commentID else { return url.map { .web($0) } ?? .none }
        let matches = sites().filter { $0.siteID == siteID }
        if let site = matches.first(where: \.hasAccount) ?? matches.first, dependenciesAvailable(site.id) {
            return .detail(site: site.id, commentID: commentID)
        }
        if let siteID, let postID {
            return .reader(siteID: siteID, postID: postID, commentID: commentID)
        }
        return url.map { .web($0) } ?? .none
    }
}
