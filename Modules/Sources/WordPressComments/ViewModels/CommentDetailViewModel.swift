import Combine
import Foundation
import WordPressAPIInternal
import WordPressShared

/// Drives the comment detail and moderation screen. Gates moderation on the
/// comment's own `CommentModerationPermission`, taken from the list row until
/// the authoritative fetch lands (so the toolbar and nav bar items render on
/// the first frame); reads the site moderator value from the shared resolver
/// to pick the fetch context; runs the authoritative detail/parent/reply-count
/// fetches; and enforces the ordering rules the design requires: no action
/// lands before the authoritative fetch, the toolbar is disabled while a
/// mutation is in flight, and an open screen still hears late status changes
/// by subscribing to coordinator events for its comment ID.
///
/// Moderation is pessimistic: the tapped action shows an in-place spinner, the
/// coordinator emits its change event only after the request succeeds, and a
/// failure posts an app-wide notice with the screen still on the true
/// pre-action state.
@MainActor
final class CommentDetailViewModel: ObservableObject {
    enum ContentState: Equatable {
        case loading
        case loaded(CommentDetail)
        case failed
    }

    /// Paintable from either the list seed or the fetched detail.
    struct Header: Equatable {
        let authorName: String
        let avatarURL: URL?
        let postID: Int64
        let date: Date?
        let status: CommentListItem.Status
    }

    /// The confirmation a trash action should present. `numberOfReplies` is
    /// unknown until the count fetch lands, so an unknown count falls back to a
    /// generic confirmation rather than silently trashing a thread.
    enum TrashConfirmation: Equatable {
        case none // 0 replies: no confirmation needed
        case generic // reply count unknown
        case withReplies
    }

    @Published private(set) var content: ContentState = .loading
    @Published private(set) var isSiteModerator: Bool? // nil = resolving
    @Published private(set) var parentPreview: CommentListItem? // "In reply to" strip
    @Published private(set) var numberOfReplies: Int? // nil = unknown
    /// The action whose request is in flight, or nil. Drives the per-button
    /// spinner and gates the toolbar synchronously (the coordinator's
    /// `isMutating` only flips after the first suspension).
    @Published private(set) var pendingAction: CommentModerationAction?
    @Published var composer: CommentComposerViewModel? // non-nil = the composer sheet is presented
    /// Set by a `.deleted` event (a confirmed delete), which turns the toolbar
    /// off and makes the view dismiss itself. Cleared by a successful
    /// authoritative fetch or a later status change proving the comment exists
    /// again.
    @Published private(set) var isDeleted = false
    @Published private(set) var isMissing = false

    private let onChange: (@MainActor (CommentDetailChange) -> Void)?
    let viewOnWeb: (@MainActor () -> Void)?

    let commentID: Int64

    /// The fetched detail once it lands, else the list seed, else nil
    /// (seedless: show placeholders). Derived so the status has one source.
    var header: Header? {
        if let detail = loadedDetail { return Header(detail: detail) }
        return seed.map(Header.init(seed:))
    }

    var loadedDetail: CommentDetail? {
        if case .loaded(let detail) = content { return detail }
        return nil
    }

    /// The comment moderation permission this screen acts on. The first
    /// source with an answer wins: the fetch's `Allow` header, the fetch's
    /// target hints, the row that opened the screen, then the site moderator
    /// value. Before the fetch lands only the row counts, so a screen opened
    /// without a row shows no moderation actions until then. A refused action
    /// revokes it for the rest of this screen's life. The result stays here:
    /// it never corrects the list row.
    var permission: CommentModerationPermission {
        if isPermissionRevoked { return .notHeld }
        let rowPermission = seed?.moderationPermission(isSiteModerator: isSiteModerator)
        guard let detail = loadedDetail else { return rowPermission ?? .unknown }
        return detail.permission.or(rowPermission ?? CommentModerationPermission(isSiteModerator: isSiteModerator))
    }

    var showsToolbar: Bool {
        !isDeleted && permission == .held
    }

    /// The toolbar's shape for the live header status (the screen's status
    /// source of truth).
    var toolbarModel: CommentModerationToolbarModel {
        .make(status: header?.status, showsToolbar: showsToolbar)
    }

    /// Enabled only on fetched truth and while no mutation is in flight. The
    /// local `pendingAction` is the synchronous double-tap guard; the
    /// coordinator's `isMutating` also covers a mutation started before this
    /// screen opened.
    var isToolbarEnabled: Bool {
        showsToolbar && canActOnLoadedDetail
    }

    var showsReply: Bool {
        guard !isDeleted else { return false }
        return header?.status == .approved || replyApprovesParent
    }

    /// Replying to a pending comment also approves it, which needs the permission.
    private var replyApprovesParent: Bool {
        header?.status == .pending && permission == .held
    }

    var canReply: Bool {
        showsReply && canActOnLoadedDetail
    }

    /// Whether the Edit menu item renders: the toolbar's seed-or-fetched gate
    /// (permission held, modeled status) plus edit context, which carries the
    /// raw text the editor needs. The server returns edit context to site
    /// moderators only, so until the fetch lands the site moderator value
    /// predicts it and Edit appears with the toolbar rather than after the
    /// whole load; `canEdit` enables it.
    var showsEdit: Bool {
        guard toolbarModel != .hidden else { return false }
        return loadedDetail?.hasEditContext ?? (isSiteModerator == true)
    }

    /// The permalink to share, or nil. Only a publicly visible (approved)
    /// comment is shareable. Sharing needs no authoritative truth, so the
    /// seed's link serves until the fetch lands.
    var shareLink: URL? {
        guard header?.status == .approved else { return nil }
        return loadedDetail?.link ?? seed?.link
    }

    /// Edit context (and thus `contentRaw`) and the modeled-status
    /// restriction both come from `showsEdit`.
    var canEdit: Bool {
        showsEdit && isToolbarEnabled
    }

    var trashConfirmation: TrashConfirmation {
        switch numberOfReplies {
        case .none: .generic
        case .some(0): .none
        case .some: .withReplies
        }
    }

    /// Wait for the reply count too, so a late count cannot overwrite a new reply.
    private var canActOnLoadedDetail: Bool {
        loadedDetail != nil && !isLoading && pendingAction == nil && !coordinator.isMutating(id: commentID)
    }

    func replyTapped() {
        guard canReply, let detail = loadedDetail else { return }
        presentComposer(.reply(parent: detail, approveParent: replyApprovesParent))
    }

    /// Presents the composer in edit mode. Mirrors `replyTapped()`.
    func editTapped() {
        guard canEdit, let detail = loadedDetail else { return }
        presentComposer(.edit(comment: detail))
    }

    private func presentComposer(_ mode: CommentComposerViewModel.Mode) {
        guard composer == nil else { return }
        composer = CommentComposerViewModel(
            mode: mode,
            coordinator: coordinator,
            draftStore: draftStore,
            tracker: tracker,
            onChange: onChange
        )
    }

    /// Dismisses the composer sheet. A successful reply posts its notice,
    /// and an edit of a comment deleted elsewhere posts the edit failure (this
    /// screen is closing too, so the notice is the only feedback). A cancel
    /// (nil) or a successful edit needs none: the edited content updates in
    /// place via the coordinator's `contentChanged` event.
    func composerClosed(_ outcome: CommentComposerViewModel.Outcome?) {
        composer = nil
        switch outcome {
        case .replied(let replyNotice, let permissionRevoked):
            if permissionRevoked { isPermissionRevoked = true }
            noticePresenter?.present(title: replyNotice)
        case .commentDeleted:
            noticePresenter?.present(title: Strings.composerErrorEditFailed)
        case .edited, nil:
            break
        }
    }

    private enum LikeState {
        case ineligible
        case loading
        case unavailable
        case loaded(Bool)
    }

    private let likeService: (any CommentLikeService)?
    @Published private var likeState: LikeState
    @Published private(set) var confirmedLikes = 0
    private var likeRead: Task<Void, Never>?
    private var isWritingLike = false
    private var likeGeneration = 0

    private let seed: CommentListItem?
    private let service: any CommentsServiceProtocol
    private let siteModerator: CommentsCapabilityResolver
    private let coordinator: CommentsModerationCoordinator
    private let draftStore: any CommentDraftStoring
    private let titleResolver: PostTitleResolver
    /// Fires `.detailViewed` once per screen, on the first successful fetch.
    private let tracker: (any CommentsTracker)?
    private let noticePresenter: (any NoticePresenting)?

    /// A load (site moderator lookup + fetch) is currently running; guards
    /// re-entry.
    @Published private var isLoading = false
    /// Set when the server refused a moderation action with a 401 or 403.
    @Published private var isPermissionRevoked = false

    private var eventSubscription: AnyCancellable?

    init(
        commentID: Int64,
        seed: CommentListItem?,
        service: any CommentsServiceProtocol,
        likeService: (any CommentLikeService)? = nil,
        siteModerator: CommentsCapabilityResolver,
        coordinator: CommentsModerationCoordinator,
        draftStore: any CommentDraftStoring,
        titleResolver: PostTitleResolver,
        tracker: (any CommentsTracker)? = nil,
        noticePresenter: (any NoticePresenting)? = nil,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil,
        viewOnWeb: (@MainActor () -> Void)? = nil
    ) {
        self.onChange = onChange
        self.viewOnWeb = viewOnWeb
        self.commentID = commentID
        self.seed = seed
        self.likeService = likeService
        likeState = likeService != nil && seed?.status == .approved ? .loading : .ineligible
        self.service = service
        self.siteModerator = siteModerator
        isSiteModerator = siteModerator.isSiteModerator
        self.coordinator = coordinator
        self.draftStore = draftStore
        self.titleResolver = titleResolver
        self.tracker = tracker
        self.noticePresenter = noticePresenter
        // Deliberately not tied to the view's appearance: pushing a child screen
        // (e.g. the parent comment) hides this one, and a status change that
        // lands meanwhile must still correct the header/toolbar. Lives for the
        // VM's lifetime.
        eventSubscription = coordinator.events.sink { [weak self] in self?.handle($0) }
    }

    func onAppear() async {
        guard loadedDetail == nil, !isLoading else { return }
        await load()
    }

    func retry() async {
        guard !isLoading else { return }
        content = .loading
        await load()
    }

    /// Runs a moderation action pessimistically: the tapped button shows a
    /// spinner while the request is in flight, and the UI changes only once the
    /// coordinator's post-success event has updated the loaded detail. Ignored
    /// unless the toolbar is enabled (authoritative truth landed and no
    /// mutation is in flight), so an action can never run before the fetch.
    func perform(_ action: CommentModerationAction) {
        guard isToolbarEnabled, let detail = loadedDetail else { return }
        pendingAction = action
        Task { [coordinator, noticePresenter, onChange, weak self] in
            do {
                try await coordinator.perform(action, on: detail, onChange: onChange)
            } catch {
                noticePresenter?.presentModerationFailure(error)
                self?.noteModerationFailure(error)
            }
            self?.pendingAction = nil
        }
    }

    /// Revokes the permission when the server refused a moderation action
    /// with a 401 or 403 (for example, the user's role changed since the list
    /// loaded), which removes the toolbar and Edit. Nothing else is
    /// invalidated: not the list, not the site moderator value. Errors the
    /// coordinator recognizes reach here as their own error or as a success,
    /// so a refusal here has no more specific meaning.
    func noteModerationFailure(_ error: Error) {
        if (error as? WpApiError)?.isPermissionRefusal == true {
            isPermissionRevoked = true
        }
    }

    // MARK: - Loading

    private func load() async {
        isLoading = true
        updateLikeEligibility(approved: seed?.status == .approved, reload: true)
        defer { isLoading = false }
        if isSiteModerator == nil {
            // A failed lookup degrades this screen to a view-context fetch (no
            // author email, IP, or Edit) without blocking it; the fetch still
            // resolves the permission.
            isSiteModerator = await siteModerator.resolve() ?? false
        }
        await runFetch()
    }

    /// Runs the authoritative fetch. Waits for any in-flight mutation to settle
    /// first, so the fetch reads post-commit state. A mutation cannot start
    /// mid-fetch from this screen (the toolbar stays disabled until the fetch
    /// lands), and a success event arriving later corrects the status anyway.
    private func runFetch() async {
        guard let isSiteModerator else { return }
        await coordinator.waitForPendingMutation(id: commentID)

        // The reply count only feeds the trash confirmation, so it is applied
        // last (`.generic` covers the gap) and skipped when the toolbar can
        // never show. It runs alongside the comment fetch when the row already
        // grants the permission, else after the fetch grants it.
        let countsRepliesEarly = permission == .held
        async let earlyReplies: Int? = countsRepliesEarly ? (try? await service.numberOfReplies(for: commentID)) : nil
        let detail: CommentDetail
        do {
            // The server refuses edit context to anyone but a site moderator,
            // even for a comment they hold the permission for.
            detail = try await service.fetchComment(id: commentID, allowsEditContext: isSiteModerator)
            isMissing = false
        } catch {
            _ = await earlyReplies
            isMissing = (error as? WpApiError)?.isMissingComment == true
            updateLikeEligibility(approved: false)
            content = .failed
            return
        }
        applyLoaded(detail)
        await loadParentPreview(for: detail)
        let replies = await earlyReplies
        guard permission == .held else { return }
        numberOfReplies = countsRepliesEarly ? replies : (try? await service.numberOfReplies(for: commentID))
    }

    private func applyLoaded(_ detail: CommentDetail) {
        let isFirstFetch = loadedDetail == nil
        // A successful authoritative fetch proves the comment exists at a known
        // status, so clear any terminal (deleted) state (re-enabling the
        // toolbar). A genuinely deleted comment never reaches here: its fetch
        // fails into `.failed`.
        isDeleted = false
        content = .loaded(detail)
        updateLikeEligibility(approved: detail.status == .approved)
        titleResolver.resolve([detail.post])
        // Fire once per screen, on the first successful fetch only.
        if isFirstFetch {
            tracker?.track(.detailViewed(commentID: commentID, postID: detail.postID))
        }
        // The list's status can be stale; broadcast the corrected status so any
        // loaded list tab reconciles without a full refetch.
        if let seed, seed.status != detail.status {
            coordinator.noteExternalStatus(id: commentID, to: detail.status)
        }
    }

    private func loadParentPreview(for detail: CommentDetail) async {
        guard let parentID = detail.parentID else {
            parentPreview = nil
            return
        }
        // The parent is always read with view context; the strip never needs
        // the author email/IP that edit context would add.
        guard let parent = try? await service.fetchComment(id: parentID, allowsEditContext: false) else {
            parentPreview = nil // failure hides the strip
            return
        }
        parentPreview = CommentListItem(detail: parent)
    }

    // MARK: - Coordinator events

    /// Routes every coordinator event: this comment's own events drive the
    /// screen; the parent's content edits (made on the parent's own detail
    /// screen) refresh the "In reply to" strip in place instead of showing a
    /// stale snippet until the next full fetch. Everything else is ignored.
    private func handle(_ event: CommentChangeEvent) {
        if event.commentID == parentPreview?.id {
            if case .contentChanged(_, let contentHTML, _) = event {
                parentPreview?.snippet = CommentListItem.snippet(fromHTML: contentHTML)
            }
            return
        }
        guard event.commentID == commentID else { return }
        switch event {
        case .statusChanged(_, let to):
            // A status change proves the comment exists at a known status. Clear
            // any prior terminal state (e.g. a delete that later proved false)
            // so the toolbar can re-enable, then apply the status. The loaded
            // detail is the screen's status source of truth (header, pill,
            // toolbar model, and Reply/Edit gating all read it).
            isDeleted = false
            updateLikeEligibility(approved: to == .approved)
            if var detail = loadedDetail {
                detail.status = to
                content = .loaded(detail)
            }
        case .deleted:
            // The comment is gone: a terminal state that turns the toolbar off
            // and dismisses the screen.
            isDeleted = true
            updateLikeEligibility(approved: false)
        case .contentChanged(_, let contentHTML, let contentRaw):
            if var detail = loadedDetail {
                detail.contentHTML = contentHTML
                detail.contentRaw = contentRaw
                content = .loaded(detail)
            }
        case .replyCreated:
            // The reply is a different comment; this screen's own status is
            // corrected by the approve step's statusChanged event when
            // relevant. Not a pure no-op, though: the cached reply count feeds
            // `trashConfirmation`, so it must be bumped when known, or a parent
            // that just gained its first reply could be trashed with no
            // confirmation.
            if let count = numberOfReplies {
                numberOfReplies = count + 1
            }
        }
    }
}

extension CommentDetailViewModel {
    var showsLike: Bool {
        switch likeState {
        case .ineligible, .unavailable: false
        case .loading, .loaded: true
        }
    }

    var canLike: Bool {
        guard case .loaded = likeState else { return false }
        return loadedDetail?.status == .approved
    }

    var isLiked: Bool {
        guard canLike, case .loaded(let liked) = likeState else { return false }
        return liked
    }

    private func updateLikeEligibility(approved: Bool, reload: Bool = false) {
        guard let likeService else { return }
        if approved && !reload {
            // A read that failed on this approval is retried only on the next full load or approval.
            guard case .ineligible = likeState else { return }
        }
        likeGeneration += 1
        likeRead?.cancel()
        likeState = approved ? .loading : .ineligible
        if approved { readLike(using: likeService, quietly: false) }
    }

    private func readLike(using service: any CommentLikeService, quietly: Bool) {
        likeRead = Task { [weak self, commentID] in
            do {
                let liked = try await service.isLiked(commentID: commentID)
                guard !Task.isCancelled else { return }
                self?.likeState = .loaded(liked)
            } catch {
                guard !Task.isCancelled, !quietly else { return }
                self?.likeState = .unavailable
            }
        }
    }

    func toggleLike() {
        guard canLike, !isWritingLike, let likeService, let detail = loadedDetail else { return }
        let requested = !isLiked
        let generation = likeGeneration
        likeRead?.cancel()
        likeState = .loaded(requested)
        isWritingLike = true

        // A write, its analytics and any failure notice outlive the screen.
        Task {
            defer { isWritingLike = false }
            do {
                let liked =
                    if requested {
                        try await likeService.like(commentID: commentID)
                    } else {
                        try await likeService.unlike(commentID: commentID)
                    }
                if generation == likeGeneration { likeState = .loaded(liked) }
                guard liked == requested else {
                    noticePresenter?.present(title: Strings.moderationFailed)
                    return
                }
                tracker?
                    .track(
                        liked
                            ? .liked(commentID: commentID, postID: detail.postID)
                            : .unliked(commentID: commentID, postID: detail.postID)
                    )
                if liked && generation == likeGeneration { confirmedLikes += 1 }
            } catch {
                noticePresenter?.present(title: Strings.moderationFailed)
                guard generation == likeGeneration else { return }
                likeState = .loaded(!requested)
                readLike(using: likeService, quietly: true)
            }
        }
    }
}

private extension CommentDetailViewModel.Header {
    init(seed: CommentListItem) {
        self.init(
            authorName: seed.authorName,
            avatarURL: seed.avatarURL,
            postID: seed.postID,
            date: seed.date,
            status: seed.status
        )
    }

    init(detail: CommentDetail) {
        self.init(
            authorName: detail.authorName,
            avatarURL: detail.avatarURL,
            postID: detail.postID,
            date: detail.date,
            status: detail.status
        )
    }
}
