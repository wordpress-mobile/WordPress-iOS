import Combine
import Foundation
import Observation
import WordPressAPIInternal

/// A moderation action the user can trigger on a comment. Restore covers both
/// unspam and untrash; the coordinator probes which bin the comment is in
/// before issuing the matching core operation.
enum CommentModerationAction: Hashable, Sendable {
    case approve // pending -> approved
    case unapprove // approved -> pending
    case spam
    case trash
    case restore
    case delete

    /// The analytics event for a successful run. Restore and delete map to no
    /// event (legacy parity: those actions have no analytics event).
    func trackedEvent(commentID: Int64, postID: Int64) -> CommentsTrackedEvent? {
        switch self {
        case .approve: .approved(commentID: commentID, postID: postID)
        case .unapprove: .unapproved(commentID: commentID, postID: postID)
        case .spam: .spammed(commentID: commentID, postID: postID)
        case .trash: .trashed(commentID: commentID, postID: postID)
        case .restore, .delete: nil
        }
    }

    /// Whether a confirmed status proves this action's goal holds. Any active
    /// status confirms a restore, because untrash/unspam reapply the saved
    /// pre-bin status (approved or pending). Delete leaves no status behind.
    func isConfirmed(by status: CommentListItem.Status) -> Bool {
        switch self {
        case .approve: status == .approved
        case .unapprove: status == .pending
        case .spam: status == .spam
        case .trash: status == .trash
        case .restore: status == .approved || status == .pending
        case .delete: false
        }
    }
}

enum CommentModerationError: Error {
    case changedElsewhere
    case statusReadFailed
    case trashNotSupported
}

struct ReplyOutcome: Equatable, Sendable {
    enum Reply: Equatable, Sendable {
        case created(CommentListItem.Status)
        case duplicate
    }

    enum ParentApproval: Equatable, Sendable {
        case approved
        case skipped
        case failed(permissionRefused: Bool)
    }

    let reply: Reply
    let parentApproval: ParentApproval
}

/// Owns every comment mutation for the feature. All state changes flow through
/// here so the coordinator can enforce two ordering rules the design requires:
///   1. One mutation in flight per comment.
///   2. A change event emitted only after the server confirms the request.
/// Because every event describes committed server state, list fetches never
/// race an unconfirmed change and no settlement, generation, or reconcile
/// machinery is needed.
///
/// A failed Trash or a same-status edit can still have reached the requested
/// status. A status read confirms the outcome unless the Trash error already
/// identifies it. Only `rest_comment_invalid_id` confirms deletion.
///
/// Deliberately UI-free so it stays testable off the main-thread UI stack.
@MainActor
@Observable
final class CommentsModerationCoordinator {
    /// Every committed change, in order. List view models apply each event;
    /// detail view models filter on their comment ID.
    let events = PassthroughSubject<CommentChangeEvent, Never>()

    private let service: any CommentsServiceProtocol
    private let tracker: (any CommentsTracker)?

    /// The in-flight mutation task per comment ID. Presence means "mutating";
    /// `waitForPendingMutation` awaits the stored task's value.
    private var inFlightMutations: [Int64: Task<Void, Never>] = [:]

    init(service: any CommentsServiceProtocol, tracker: (any CommentsTracker)? = nil) {
        self.service = service
        self.tracker = tracker
    }

    var inFlightIDs: Set<Int64> { Set(inFlightMutations.keys) }

    func isMutating(id: Int64) -> Bool {
        inFlightMutations[id] != nil
    }

    /// Awaits any in-flight mutation for the comment (re-entry race guard).
    func waitForPendingMutation(id: Int64) async {
        await inFlightMutations[id]?.value
    }

    /// Holds the parent's mutation slot through reply creation and optional approval.
    func reply(
        to parent: CommentDetail,
        content: String,
        approveParent: Bool,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil
    ) async throws -> ReplyOutcome {
        try await holdingSlot(for: parent.id, waitingForSlot: true, onChange: onChange) { [weak self] in
            guard let self else { throw CancellationError() }
            let created: CommentDetail?
            do {
                created = try await self.service.createReply(
                    postID: parent.postID,
                    parentID: parent.id,
                    content: content
                )
            } catch {
                // comment_duplicate proves this author already has this exact
                // content on this post (core never accepts it twice), so an
                // earlier send landed (timeout-after-commit). Continue the
                // chain rather than failing, or the promised parent approval
                // would be silently dropped on the retry path.
                guard (error as? WpApiError)?.wpErrorCode == .CommentDuplicate else { throw error }
                created = nil
            }
            self.tracker?.track(.repliedTo(commentID: parent.id, postID: parent.postID))
            // Loaded tabs reconcile the parent before inserting the reply.
            let approval = approveParent ? await self.approveIfStillPending(parent) : .skipped
            if let created {
                self.events.send(.replyCreated(parentID: parent.id, reply: CommentListItem(detail: created)))
            }
            return ReplyOutcome(reply: created.map { .created($0.status) } ?? .duplicate, parentApproval: approval)
        }
    }

    private func approveIfStillPending(_ parent: CommentDetail) async -> ReplyOutcome.ParentApproval {
        // Another moderator may have moved the parent to Spam or Trash while the composer was open.
        let status: CommentListItem.Status
        do {
            status = try await service.fetchStatus(id: parent.id)
        } catch {
            if (error as? WpApiError)?.isMissingComment == true {
                events.send(.deleted(id: parent.id))
            }
            return .skipped
        }
        guard status == .pending else {
            noteExternalStatus(id: parent.id, to: status)
            return .skipped
        }
        do {
            let event = try await runModeration(.approve, id: parent.id, postID: parent.postID)
            return event == .statusChanged(id: parent.id, to: .approved) ? .approved : .failed(permissionRefused: false)
        } catch {
            return .failed(permissionRefused: (error as? WpApiError)?.isPermissionRefusal == true)
        }
    }

    /// Replaces the comment's content. Pessimistic and reconcile-free: a
    /// thrown edit may still have landed (timeout-after-commit), but a retry
    /// re-sends this user's content and comment edits are last-writer-wins,
    /// matching wp-admin (which locks posts but not comments). Accepted
    /// limitation; see the design doc. The response also carries the
    /// authoritative server status; a status correction is emitted alongside
    /// the content change when it disagrees with `comment.status`.
    ///
    /// On `rest_comment_invalid_id`, emit `.deleted` before rethrowing so
    /// the detail closes and lists remove the missing comment.
    func editContent(
        on comment: CommentDetail,
        newContent: String,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil
    ) async throws -> CommentDetail {
        try await holdingSlot(for: comment.id, waitingForSlot: true, onChange: onChange) { [weak self] in
            guard let self else { throw CancellationError() }
            let updated: CommentDetail
            do {
                updated = try await self.service.updateContent(id: comment.id, content: newContent)
            } catch {
                if (error as? WpApiError)?.isMissingComment == true {
                    self.events.send(.deleted(id: comment.id))
                }
                throw error
            }
            self.events.send(
                .contentChanged(id: comment.id, contentHTML: updated.contentHTML, contentRaw: updated.contentRaw)
            )
            // Editing content never changes status server-side, so this only
            // fires when a concurrent moderator or plugin changed it while the
            // editor was open; the correction keeps Reply gating and list-tab
            // membership from going stale.
            if updated.status != comment.status {
                self.events.send(.statusChanged(id: comment.id, to: updated.status))
            }
            self.tracker?.track(.edited(commentID: comment.id, postID: comment.postID))
            return updated
        }
    }

    /// Broadcasts a confirmed status without crediting a moderation action,
    /// so detail screens and loaded list tabs reconcile the server state.
    func noteExternalStatus(id: Int64, to: CommentListItem.Status) {
        events.send(.statusChanged(id: id, to: to))
    }

    /// Runs `action` pessimistically, emitting changes only after server
    /// confirmation. Returns this submission's confirmed event, or nil if the
    /// comment's slot was busy and no request ran. If the action failed, throws
    /// the original error, or `CommentModerationError.trashNotSupported` when
    /// the site refuses Trash, after broadcasting any status confirmed by a
    /// status read.
    @discardableResult
    func perform(
        _ action: CommentModerationAction,
        on comment: CommentDetail,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil
    ) async throws -> CommentChangeEvent? {
        try await perform(action, id: comment.id, postID: comment.postID, expectedStatus: nil, onChange: onChange)
    }

    /// A row can be stale, so approve and unapprove first read the server
    /// status and throw `CommentModerationError.changedElsewhere` when it no
    /// longer matches the row. Restore already reads the status before writing.
    @discardableResult
    func perform(_ action: CommentModerationAction, on row: CommentListItem) async throws -> CommentChangeEvent? {
        let expected = action == .approve || action == .unapprove ? row.status : nil
        return try await perform(action, id: row.id, postID: row.postID, expectedStatus: expected)
    }

    private func perform(
        _ action: CommentModerationAction,
        id: Int64,
        postID: Int64,
        expectedStatus: CommentListItem.Status?,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil
    ) async throws -> CommentChangeEvent? {
        guard !isMutating(id: id) else { return nil }
        return try await holdingSlot(for: id, onChange: onChange) {
            if let expectedStatus {
                try await self.confirmStatus(id: id, is: expectedStatus)
            }
            return try await self.runModeration(action, id: id, postID: postID)
        }
    }

    private func confirmStatus(id: Int64, is expected: CommentListItem.Status) async throws {
        let current: CommentListItem.Status
        do {
            current = try await service.fetchStatus(id: id)
        } catch {
            if (error as? WpApiError)?.isMissingComment == true {
                events.send(.deleted(id: id))
            }
            throw CommentModerationError.statusReadFailed
        }
        guard current == expected else {
            noteExternalStatus(id: id, to: current)
            throw CommentModerationError.changedElsewhere
        }
    }

    /// Runs `body` in an unstructured task that owns the comment's in-flight
    /// slot, so the mutation outlives a popped screen while the caller can
    /// still await its outcome. The slot claim happens synchronously before any
    /// suspension, so no second claimant can interleave.
    ///
    /// With `waitingForSlot`, a busy slot is awaited instead of being the
    /// caller's problem. The check repeats after every wait rather than
    /// awaiting once: two callers can both be suspended on the same in-flight
    /// task and both resume once it completes. Looping lets only the first
    /// claimant proceed; the second waits on that new claim instead.
    private func holdingSlot<T: Sendable>(
        for id: Int64,
        waitingForSlot: Bool = false,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil,
        _ body: @escaping @MainActor () async throws -> T
    ) async throws -> T {
        while waitingForSlot, isMutating(id: id) {
            await waitForPendingMutation(id: id)
        }
        let chain = Task {
            let observer = onChange.map { handler in
                events.sink { event in
                    if event.commentID == id { handler(CommentDetailChange(event)) }
                }
            }
            defer { observer?.cancel() }
            return try await body()
        }
        let slot = Task { [weak self] in
            _ = try? await chain.value
            self?.inFlightMutations[id] = nil
        }
        inFlightMutations[id] = slot
        // Await the slot first so `isMutating` is false by the time the caller
        // resumes; the chain has already settled when the slot clears.
        await slot.value
        return try await chain.value
    }

    /// Runs one moderation request. The change event is emitted only after the
    /// server confirms, so every event describes committed state and list
    /// fetches never race an unconfirmed change.
    private func runModeration(
        _ action: CommentModerationAction,
        id: Int64,
        postID: Int64
    ) async throws -> CommentChangeEvent {
        do {
            let event = try await execute(action, id: id)
            succeed(action, id: id, postID: postID, event: event)
            return event
        } catch {
            return try await mapFailure(error, action: action, id: id, postID: postID)
        }
    }

    /// Issues the request for `action` and returns the change event describing
    /// the state the comment landed on.
    private func execute(_ action: CommentModerationAction, id: Int64) async throws -> CommentChangeEvent {
        switch action {
        case .approve:
            return .statusChanged(id: id, to: try await service.setStatus(id: id, .approved).status)
        case .unapprove:
            return .statusChanged(id: id, to: try await service.setStatus(id: id, .pending).status)
        case .spam:
            return .statusChanged(id: id, to: try await service.setStatus(id: id, .spam).status)
        case .trash:
            try await service.trash(id: id) // response carries no body
            return .statusChanged(id: id, to: .trash)
        case .restore:
            // Restore (unspam/untrash) is the only non-idempotent action. Core
            // restores in three steps: read the saved pre-bin status, reapply
            // it, then delete the saved value. So a second restore finds no
            // saved status, defaults to pending, and silently downgrades a
            // comment that had been restored to approved.
            //
            // Guard against that by probing the current status first:
            //   - Still .spam/.trash: genuinely in the bin, so restore it.
            //   - Any other status: it already left the bin (an earlier attempt
            //     landed, or another moderator moved it), so report that status
            //     and skip the corrupting second restore.
            // A failed probe throws and is handled as an ordinary failure, so no
            // restore runs on an unconfirmed state.
            let status = try await service.fetchStatus(id: id)
            guard status == .spam || status == .trash else { return .statusChanged(id: id, to: status) }
            // Restore from the probed bin, not the (possibly stale) status the
            // tap captured, so a comment another moderator moved between spam
            // and trash still runs the matching unspam/untrash hooks.
            //
            // Residual race (accepted): a restore can commit but lose its
            // response while PHP is still writing. An immediate retry would then
            // probe the still-pre-commit bin status, issue a second restore, and
            // hit the pending downgrade above. Why we accept it:
            //   1. The toolbar is disabled during a request, so a retry only
            //      follows a resolved error.
            //   2. If the first call did commit, losing its response means
            //      enough time passed that the fast untrash already landed, so
            //      the probe reads the active status and no second restore runs.
            //   3. If it genuinely failed, the probe reads the bin and the retry
            //      is safe.
            //   4. The gap only opens when a server-side untrash is slower than
            //      the client/proxy timeout (a pathological plugin hook); even
            //      then the downgrade is conservative and visible in Pending.
            // Closing it fully would need a restore-only recheck state (the
            // machinery this rewrite removed) or a server-side idempotent
            // restore.
            return .statusChanged(id: id, to: try await service.restore(id: id, from: status).status)
        case .delete:
            try await service.delete(id: id)
            return .deleted(id: id)
        }
    }

    /// Emits the single post-success event and fires the action's analytics
    /// event.
    private func succeed(_ action: CommentModerationAction, id: Int64, postID: Int64, event: CommentChangeEvent) {
        events.send(event)
        if let tracked = action.trackedEvent(commentID: id, postID: postID) {
            tracker?.track(tracked)
        }
    }

    private func mapFailure(
        _ originalError: Error,
        action: CommentModerationAction,
        id: Int64,
        postID: Int64
    ) async throws -> CommentChangeEvent {
        let apiError = originalError as? WpApiError
        if apiError?.isMissingComment == true {
            let event = CommentChangeEvent.deleted(id: id)
            events.send(event)
            if action == .delete { return event }
            throw originalError
        }

        if action == .trash, apiError?.wpErrorCode == .TrashNotSupported {
            throw CommentModerationError.trashNotSupported
        }

        let status: CommentListItem.Status
        if action == .trash, apiError?.wpErrorCode == .AlreadyTrashed {
            status = .trash
        } else {
            // A proxy or a lost response can hide an already-applied Trash.
            // Core also refuses a status update when the requested status holds.
            guard action == .trash || apiError?.wpErrorCode == .CommentFailedEdit else { throw originalError }
            do {
                status = try await service.fetchStatus(id: id)
            } catch {
                if action == .trash, (error as? WpApiError)?.isMissingComment == true {
                    events.send(.deleted(id: id))
                }
                throw originalError
            }
        }

        guard action.isConfirmed(by: status) else {
            noteExternalStatus(id: id, to: status)
            throw originalError
        }
        let event = CommentChangeEvent.statusChanged(id: id, to: status)
        succeed(action, id: id, postID: postID, event: event)
        return event
    }
}
