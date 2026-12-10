import Foundation

enum Strings {
    static let title = NSLocalizedString(
        "commentsList.screen.title",
        value: "Comments",
        comment: "Title for the comments list screen"
    )

    static let tabAll = NSLocalizedString(
        "commentsList.tab.all",
        value: "All",
        comment: "Tab title showing pending and approved comments"
    )

    static let tabPending = NSLocalizedString(
        "commentsList.tab.pending",
        value: "Pending",
        comment: "Tab title showing comments awaiting moderation"
    )

    static let tabApproved = NSLocalizedString(
        "commentsList.tab.approved",
        value: "Approved",
        comment: "Tab title showing approved comments"
    )

    static let tabSpam = NSLocalizedString(
        "commentsList.tab.spam",
        value: "Spam",
        comment: "Tab title showing comments marked as spam"
    )

    static let tabTrash = NSLocalizedString(
        "commentsList.tab.trash",
        value: "Trash",
        comment: "Tab title showing trashed comments"
    )

    static let emptyAll = NSLocalizedString(
        "commentsList.empty.all",
        value: "No comments yet",
        comment: "Empty state message on the All tab"
    )

    static let emptyPending = NSLocalizedString(
        "commentsList.empty.pending",
        value: "No pending comments",
        comment: "Empty state message on the Pending tab"
    )

    static let emptyApproved = NSLocalizedString(
        "commentsList.empty.approved",
        value: "No approved comments",
        comment: "Empty state message on the Approved tab"
    )

    static let emptySpam = NSLocalizedString(
        "commentsList.empty.spam",
        value: "No spam comments",
        comment: "Empty state message on the Spam tab"
    )

    static let emptyTrash = NSLocalizedString(
        "commentsList.empty.trash",
        value: "No trashed comments",
        comment: "Empty state message on the Trash tab"
    )

    static let errorTitle = NSLocalizedString(
        "commentsList.error.title",
        value: "Couldn't load comments",
        comment: "Error state title when the comments list fails to load"
    )

    static let errorRetry = NSLocalizedString(
        "commentsList.error.retry",
        value: "Try again",
        comment: "Button label to retry loading comments after an error"
    )

    static let anonymousAuthor = NSLocalizedString(
        "commentsList.row.anonymousAuthor",
        value: "Anonymous",
        comment: "Author name shown when a comment has no author name"
    )

    static let authorOnPost = NSLocalizedString(
        "commentsList.row.authorOnPost",
        value: "%1$@ on %2$@",
        comment: "Comment row headline. %1$@ is the comment author, %2$@ is the post title."
    )

    static let updating = NSLocalizedString(
        "commentsList.row.updating",
        value: "Updating",
        comment: "Accessibility value while a comment row has a request in progress"
    )

    static let changedElsewhere = NSLocalizedString(
        "commentsList.moderation.changedElsewhere",
        value: "This comment was changed elsewhere.",
        comment: "Notice when a comment's status changed before the user swiped its row"
    )

    static let moderationFailed = NSLocalizedString(
        "commentDetail.moderation.failed",
        value: "That action couldn't be completed. Please try again.",
        comment:
            "Notice shown when a moderation action failed; the comment keeps its pre-action status and the user can retry"
    )

    static let moderationNotPermitted = NSLocalizedString(
        "commentDetail.moderation.notPermitted",
        value: "You don't have permission to do that.",
        comment: "Notice when the site refuses a moderation action because the user lacks permission for this comment"
    )

    static let trashNotSupported = NSLocalizedString(
        "commentDetail.moderation.trashNotSupported",
        value: "This site has Trash turned off.",
        comment: "Notice when the site refuses to move a comment to Trash because Trash is disabled"
    )

    static let statusApproved = NSLocalizedString(
        "commentDetail.status.approved",
        value: "Approved",
        comment: "Status label on the comment detail screen for an approved comment"
    )

    static let statusPending = NSLocalizedString(
        "commentDetail.status.pending",
        value: "Pending",
        comment: "Status label for a comment awaiting moderation, on the comment detail screen and in the list"
    )

    static let statusSpam = NSLocalizedString(
        "commentDetail.status.spam",
        value: "Spam",
        comment: "Status label on the comment detail screen for a comment marked as spam"
    )

    static let statusTrash = NSLocalizedString(
        "commentDetail.status.trash",
        value: "Trashed",
        comment: "Status label on the comment detail screen for a trashed comment"
    )

    static let authorHeaderOnPost = NSLocalizedString(
        "commentDetail.header.onPost",
        value: "on %@",
        comment: "Secondary line under the comment author. %@ is the post title the comment was left on."
    )

    static let infoDateLabel = NSLocalizedString(
        "commentDetail.info.date",
        value: "Date",
        comment: "Label for the full comment date row in the author info sheet"
    )

    static let infoWebsiteLabel = NSLocalizedString(
        "commentDetail.info.website",
        value: "Website",
        comment: "Label for the author website row in the author info sheet"
    )

    static let infoEmailLabel = NSLocalizedString(
        "commentDetail.info.email",
        value: "Email",
        comment: "Label for the author email row in the author info sheet"
    )

    static let infoIPLabel = NSLocalizedString(
        "commentDetail.info.ipAddress",
        value: "IP address",
        comment: "Label for the author IP address row in the author info sheet"
    )

    static let inReplyToFormat = NSLocalizedString(
        "commentDetail.parent.inReplyTo",
        value: "In reply to %@",
        comment: "Prefix of the parent-comment strip. %@ is the parent comment's author name."
    )

    static let approve = NSLocalizedString(
        "commentDetail.action.approve",
        value: "Approve",
        comment: "Moderation toolbar button that approves a pending comment"
    )

    static let spam = NSLocalizedString(
        "commentDetail.action.spam",
        value: "Spam",
        comment: "Moderation toolbar button that marks a comment as spam"
    )

    static let trash = NSLocalizedString(
        "commentDetail.action.trash",
        value: "Trash",
        comment: "Moderation toolbar button that moves a comment to the trash"
    )

    static let moveToPending = NSLocalizedString(
        "commentDetail.action.moveToPending",
        value: "Move to Pending",
        comment: "Moderation menu item that returns an approved comment to the pending state"
    )

    static let restore = NSLocalizedString(
        "commentDetail.action.restore",
        value: "Restore",
        comment: "Moderation toolbar button that restores a comment from spam or trash"
    )

    static let deletePermanently = NSLocalizedString(
        "commentDetail.action.deletePermanently",
        value: "Delete Permanently",
        comment: "Moderation toolbar button that permanently deletes a comment"
    )

    static let detailMoreActions = NSLocalizedString(
        "commentDetail.action.moreActions",
        value: "More",
        comment: "Accessibility label for the overflow menu button on the comment detail screen"
    )

    static let trashConfirmButton = NSLocalizedString(
        "commentDetail.confirm.trashButton",
        value: "Move to Trash",
        comment: "Confirmation button that trashes a comment"
    )

    static let trashConfirmGenericTitle = NSLocalizedString(
        "commentDetail.confirm.trashGeneric",
        value: "Move this comment to the trash?",
        comment: "Confirmation title shown before trashing a comment whose reply count is unknown"
    )

    static let trashHasReplies = NSLocalizedString(
        "commentDetail.confirm.trashHasReplies",
        value: "This comment has replies. Trash it anyway?",
        comment:
            "Confirmation title before trashing a comment that has replies. Warns the moderator that the comment has replies. Trashing the comment does not trash its replies."
    )

    static let deleteConfirmTitle = NSLocalizedString(
        "commentDetail.confirm.deleteTitle",
        value: "Delete this comment permanently?",
        comment: "Confirmation title shown before permanently deleting a comment"
    )

    static let deleteConfirmMessage = NSLocalizedString(
        "commentDetail.confirm.deleteMessage",
        value: "This can't be undone.",
        comment: "Confirmation message shown before permanently deleting a comment"
    )

    static let detailErrorTitle = NSLocalizedString(
        "commentDetail.error.title",
        value: "Couldn't load this comment",
        comment: "Error state title when the comment detail fails to load"
    )

    static let composerReplyTitle = NSLocalizedString(
        "commentComposer.title.reply",
        value: "Reply",
        comment: "Title of the compose screen for replying to a comment"
    )

    static let composerEditTitle = NSLocalizedString(
        "commentComposer.title.edit",
        value: "Edit Comment",
        comment: "Title of the compose screen for editing a comment"
    )

    static let composerPlaceholder = NSLocalizedString(
        "commentComposer.placeholder",
        value: "Leave a reply…",
        comment: "Placeholder text in the composer text input field"
    )

    static let composerSend = NSLocalizedString(
        "commentComposer.action.send",
        value: "Send",
        comment: "Button label to send a new reply"
    )

    static let composerSending = NSLocalizedString(
        "commentComposer.accessibility.sending",
        value: "Sending reply",
        comment: "VoiceOver announcement made when a reply starts sending"
    )

    static let composerSave = NSLocalizedString(
        "commentComposer.action.save",
        value: "Save",
        comment: "Button label to save changes to an edited comment"
    )

    static let composerSaving = NSLocalizedString(
        "commentComposer.accessibility.saving",
        value: "Saving changes",
        comment: "VoiceOver announcement made when changes to an edited comment start saving"
    )

    static let composerCancel = NSLocalizedString(
        "commentComposer.action.cancel",
        value: "Cancel",
        comment: "Button label to cancel composing or editing a comment"
    )

    static let composerApproveNote = NSLocalizedString(
        "commentComposer.approveNote",
        value: "Sending will also approve this comment.",
        comment: "Note explaining that sending a reply will also approve the pending comment"
    )

    static let composerSaveDraft = NSLocalizedString(
        "commentComposer.action.saveDraft",
        value: "Save Draft",
        comment: "Button label to save the current text as a draft"
    )

    static let composerDeleteDraft = NSLocalizedString(
        "commentComposer.action.deleteDraft",
        value: "Delete Draft",
        comment: "Button label to delete a saved draft"
    )

    static let composerKeepEditing = NSLocalizedString(
        "commentComposer.action.keepEditing",
        value: "Keep Editing",
        comment: "Button label to continue editing instead of discarding changes"
    )

    static let composerDiscardChanges = NSLocalizedString(
        "commentComposer.action.discardChanges",
        value: "Discard Changes",
        comment: "Button label to discard unsaved changes to a comment"
    )

    static let composerErrorClosed = NSLocalizedString(
        "commentComposer.error.closed",
        value: "Comments are closed for this post.",
        comment: "Error message shown when comments are disabled for the post"
    )

    static let composerErrorFlood = NSLocalizedString(
        "commentComposer.error.flood",
        value: "You're replying too quickly. Wait a moment and try again.",
        comment: "Shown when the site asks the user to wait before replying again"
    )

    static let composerErrorReplyPermission = NSLocalizedString(
        "commentComposer.error.replyPermission",
        value: "You don't have permission to reply to this comment.",
        comment: "Shown when the site refuses permission to reply"
    )

    static let composerErrorReplyFailed = NSLocalizedString(
        "commentComposer.error.replyFailed",
        value: "Failed to send reply.",
        comment: "Error message shown when sending a reply fails"
    )

    static let composerErrorEditFailed = NSLocalizedString(
        "commentComposer.error.editFailed",
        value: "Failed to save changes.",
        comment: "Error message shown when editing a comment fails"
    )

    static let noticeReplySent = NSLocalizedString(
        "commentComposer.notice.replySent",
        value: "Reply sent.",
        comment: "Notice shown after a reply is successfully sent"
    )

    static let noticeReplyPending = NSLocalizedString(
        "commentComposer.notice.replyPending",
        value: "Reply submitted for moderation.",
        comment: "Notice shown when a reply is submitted and awaiting moderation"
    )

    static let noticeReplySpam = NSLocalizedString(
        "commentComposer.notice.replySpam",
        value: "Reply was marked as spam.",
        comment: "Notice after the site marks the submitted reply as spam"
    )

    static let noticeReplyTrash = NSLocalizedString(
        "commentComposer.notice.replyTrash",
        value: "Reply was moved to Trash.",
        comment: "Notice after the site moves the submitted reply to Trash"
    )

    static let noticeReplyApprovalFailed = NSLocalizedString(
        "commentComposer.notice.replyApprovalFailed",
        value: "Reply sent, but the comment couldn't be approved.",
        comment: "Notice when the reply was submitted but approval of its parent failed"
    )

    static let noticeReplyAlreadyPosted = NSLocalizedString(
        "commentComposer.notice.replyAlreadyPosted",
        value: "This reply has already been posted.",
        comment: "Notice shown when attempting to post a reply that was already submitted"
    )

    static let detailViewOnWeb = NSLocalizedString(
        "commentDetail.action.viewOnWeb",
        value: "View on web",
        comment: "Opens the notification in the web browser when its comment cannot load"
    )

    static let detailLike = NSLocalizedString(
        "commentDetail.action.like",
        value: "Like",
        comment: "Button to add or remove your like on a comment"
    )

    static let detailReply = NSLocalizedString(
        "commentDetail.action.reply",
        value: "Reply",
        comment: "Button label to reply to a comment on the detail screen"
    )

    static let detailEdit = NSLocalizedString(
        "commentDetail.action.edit",
        value: "Edit",
        comment: "Button label to edit a comment on the detail screen"
    )
}
