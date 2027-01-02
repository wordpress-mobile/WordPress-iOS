import Foundation

/// Whether the signed-in user may change one comment's status or content.
/// Decided per comment: an Author holds it for comments on their own posts
/// only. Distinct from the site-wide site moderator value, which only selects
/// the fetch context and serves as the last fallback.
enum CommentModerationPermission: Equatable, Sendable {
    case held
    case notHeld
    /// The source gave no answer (no hint, no header, or an unexpected shape).
    case unknown

    /// Reads a list of allowed HTTP methods, from `targetHints.allow` or the
    /// `Allow` response header. Core checks update and delete with the same
    /// permission, so an update method alone decides. Each entry may hold
    /// several comma-separated methods, as a raw header value does. Nil or an
    /// empty list gives `.unknown`.
    init(allowedMethods: [String]?) {
        let methods = (allowedMethods ?? [])
            .flatMap { $0.split(separator: ",") }
            .map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
            .filter { !$0.isEmpty }
        guard !methods.isEmpty else {
            self = .unknown
            return
        }
        let updateMethods: Set<String> = ["POST", "PUT", "PATCH"]
        self = methods.contains(where: updateMethods.contains) ? .held : .notHeld
    }

    /// The site moderator fallback: held for a site moderator, not held
    /// otherwise, including while the lookup is pending or after it failed.
    init(isSiteModerator: Bool?) {
        self = isSiteModerator == true ? .held : .notHeld
    }

    /// This value, or `fallback` when this source gave no answer.
    func or(_ fallback: CommentModerationPermission) -> CommentModerationPermission {
        self == .unknown ? fallback : self
    }
}
