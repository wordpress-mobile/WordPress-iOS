import Foundation
import WordPressAPIInternal
import WordPressShared

/// Drives the reply/edit composer sheet. Every mutation delegates to
/// `CommentsModerationCoordinator`. `Identifiable` (by object identity) so the
/// detail screen can present it with `.sheet(item:)`.
@MainActor
final class CommentComposerViewModel: ObservableObject, Identifiable {
    enum Mode: Equatable {
        case reply(parent: CommentDetail, approveParent: Bool = false)
        case edit(comment: CommentDetail)

        /// The comment whose draft this composer owns. Only replies keep
        /// drafts (legacy parity); edit mode never touches the store.
        var draftCommentID: Int64? {
            switch self {
            case .reply(let parent, _): parent.id
            case .edit: nil
            }
        }

        /// The text the composer opens with: the original content for an
        /// edit, empty for a reply (the caller layers a restored draft over it).
        var originalText: String {
            switch self {
            case .reply: ""
            case .edit(let comment): comment.contentRaw ?? ""
            }
        }

        var failureMessage: String {
            switch self {
            case .reply: Strings.composerErrorReplyFailed
            case .edit: Strings.composerErrorEditFailed
            }
        }
    }

    /// What the detail screen shows after the sheet dismisses.
    enum Outcome: Equatable {
        case replied(notice: String, permissionRevoked: Bool = false)
        case edited
        /// The edited comment no longer exists on the server. The sheet
        /// closes instead of showing an in-sheet error, because the
        /// coordinator's `.deleted` event also closes the detail screen
        /// beneath it; the detail screen reports the failure as a notice.
        case commentDeleted
    }

    @Published var text: String
    @Published private(set) var isSending = false
    @Published private(set) var errorMessage: String?

    let mode: Mode
    /// Reply mode only: the parent's author and one-line snippet, derived
    /// once (the sheet re-renders on every keystroke).
    let parentPreview: CommentListItem?

    var title: String {
        switch mode {
        case .reply: Strings.composerReplyTitle
        case .edit: Strings.composerEditTitle
        }
    }

    var sendButtonTitle: String {
        switch mode {
        case .reply: Strings.composerSend
        case .edit: Strings.composerSave
        }
    }

    var sendingAnnouncement: String {
        switch mode {
        case .reply: Strings.composerSending
        case .edit: Strings.composerSaving
        }
    }

    /// Nil in edit mode: a cleared edit is a rewrite, not a reply, and the
    /// legacy edit screen showed no placeholder either.
    var placeholder: String? {
        switch mode {
        case .reply: Strings.composerPlaceholder
        case .edit: nil
        }
    }

    var canSend: Bool {
        isDirty && !trimmedText.isEmpty
    }

    /// Reply mode only: sending will also approve the pending parent.
    var showsApproveNote: Bool {
        guard case .reply(_, let approveParent) = mode else { return false }
        return approveParent
    }

    /// Whether cancelling should ask before discarding: a reply with any
    /// non-blank text, or an edit that differs from the original.
    var isDirty: Bool {
        trimmedText != mode.originalText.trim()
    }

    private var trimmedText: String {
        text.trim()
    }

    private let onChange: (@MainActor (CommentDetailChange) -> Void)?
    private let coordinator: CommentsModerationCoordinator
    private let draftStore: any CommentDraftStoring
    private let tracker: (any CommentsTracker)?

    init(
        mode: Mode,
        coordinator: CommentsModerationCoordinator,
        draftStore: any CommentDraftStoring,
        tracker: (any CommentsTracker)? = nil,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil
    ) {
        self.onChange = onChange
        self.mode = mode
        self.coordinator = coordinator
        self.draftStore = draftStore
        self.tracker = tracker
        switch mode {
        case .reply(let parent, _):
            parentPreview = CommentListItem(detail: parent)
            text = draftStore.loadDraft(commentID: parent.id) ?? ""
        case .edit(let comment):
            parentPreview = nil
            text = mode.originalText
            // Matches legacy, which fires its edit-entry event when the
            // editor opens. Reply mode has no equivalent: the coordinator
            // tracks `.repliedTo` once the send succeeds.
            tracker?.track(.editorOpened(commentID: comment.id, postID: comment.postID))
        }
    }

    func send() async -> Outcome? {
        guard canSend, !isSending else { return nil }
        errorMessage = nil
        isSending = true
        defer { isSending = false }

        do {
            switch mode {
            case .reply(let parent, let approveParent):
                let outcome = try await coordinator.reply(
                    to: parent,
                    content: trimmedText,
                    approveParent: approveParent,
                    onChange: onChange
                )
                draftStore.deleteDraft(commentID: parent.id)
                return composerOutcome(for: outcome)
            case .edit(let comment):
                _ = try await coordinator.editContent(on: comment, newContent: trimmedText, onChange: onChange)
                return .edited
            }
        } catch {
            if case .edit = mode, (error as? WpApiError)?.isMissingComment == true {
                return .commentDeleted
            }
            errorMessage = errorText(for: error)
            return nil
        }
    }

    /// Reply mode only: keeps the current text for the next time the composer
    /// opens on this parent.
    func saveDraft() {
        guard let id = mode.draftCommentID else { return }
        draftStore.saveDraft(text, commentID: id)
    }

    func deleteDraft() {
        guard let id = mode.draftCommentID else { return }
        draftStore.deleteDraft(commentID: id)
    }

    /// Runs when the sheet closes. The blank exits (Cancel, swipe-down) skip
    /// the draft prompt, so a restored draft the user cleared is dropped here
    /// instead of coming back on the next open.
    func deleteDraftIfBlank() {
        guard let id = mode.draftCommentID, trimmedText.isEmpty else { return }
        draftStore.deleteDraft(commentID: id)
    }

    private func composerOutcome(for result: ReplyOutcome) -> Outcome {
        if case .failed(let permissionRefused) = result.parentApproval {
            return .replied(notice: Strings.noticeReplyApprovalFailed, permissionRevoked: permissionRefused)
        }
        let notice =
            switch result.reply {
            case .duplicate: Strings.noticeReplyAlreadyPosted
            case .created(.approved): Strings.noticeReplySent
            case .created(.spam): Strings.noticeReplySpam
            case .created(.trash): Strings.noticeReplyTrash
            case .created(.pending), .created(.other): Strings.noticeReplyPending
            }
        return .replied(notice: notice)
    }

    private func errorText(for error: Error) -> String {
        let apiError = error as? WpApiError
        if apiError?.wpErrorCode == .CommentClosed {
            return Strings.composerErrorClosed
        }
        guard case .reply = mode else { return mode.failureMessage }
        if apiError?.wpErrorCode == .CommentFlood {
            return Strings.composerErrorFlood
        }
        if apiError?.isPermissionRefusal == true {
            return Strings.composerErrorReplyPermission
        }
        return mode.failureMessage
    }
}
