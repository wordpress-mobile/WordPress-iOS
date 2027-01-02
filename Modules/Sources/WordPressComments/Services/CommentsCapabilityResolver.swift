import Combine

/// Resolves the site moderator value once per comments session and caches
/// the answer, so every detail screen can read it synchronously at init (its
/// toolbar and nav bar items then render on the first frame and take part in
/// the push transition). Concurrent callers share one lookup. A failed lookup
/// is not cached: the value stays nil and the next call retries.
///
/// The value selects the detail's fetch context and is the last fallback for
/// the per-comment `CommentModerationPermission`; it never gates an action on
/// its own. Published so lists can re-resolve rows without hints when it lands.
@MainActor
final class CommentsCapabilityResolver: ObservableObject {
    /// Whether the user is a site moderator (holds the site-wide
    /// `moderate_comments` capability) once a lookup succeeded; nil while
    /// unknown.
    @Published private(set) var isSiteModerator: Bool?

    private let capabilities: any CommentsCapabilitiesProtocol
    private var lookup: Task<Bool?, Never>?

    init(capabilities: any CommentsCapabilitiesProtocol) {
        self.capabilities = capabilities
    }

    /// Starts a lookup unless the answer is known or one is already running.
    func prefetch() {
        guard isSiteModerator == nil else { return }
        _ = lookupIfNeeded()
    }

    /// The cached answer, else the result of the running or a fresh lookup.
    /// Nil when that lookup fails.
    func resolve() async -> Bool? {
        if let isSiteModerator { return isSiteModerator }
        return await lookupIfNeeded().value
    }

    private func lookupIfNeeded() -> Task<Bool?, Never> {
        if let lookup { return lookup }
        let task = Task { [weak self, capabilities] () -> Bool? in
            let result = try? await capabilities.canModerateComments()
            self?.isSiteModerator = result
            self?.lookup = nil
            return result
        }
        lookup = task
        return task
    }
}
