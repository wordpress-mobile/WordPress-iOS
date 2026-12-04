import Foundation
import SwiftUI
import WordPressAPI
import WordPressData
import WordPressShared

final class SubmitFeedbackViewController: UIViewController {
    private var source: String
    private var feedbackPrefix: String?

    init(source: String, feedbackPrefix: String? = nil) {
        self.source = source
        self.feedbackPrefix = feedbackPrefix
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .formSheet
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let viewController = UIHostingController(
            rootView: SubmitFeedbackView(presentingViewController: self, source: source, feedbackPrefix: feedbackPrefix)
        )

        let navigationController = UINavigationController(rootViewController: viewController)

        addChild(navigationController)
        view.addSubview(navigationController.view)
        navigationController.view.translatesAutoresizingMaskIntoConstraints = false
        view.pinSubviewToAllEdges(navigationController.view)
        navigationController.didMove(toParent: self)
    }
}

private struct SubmitFeedbackView: View {
    weak var presentingViewController: UIViewController?
    let source: String
    let feedbackPrefix: String?

    @State private var text = ""
    @State private var email = ""
    @State private var isSubmitting = false
    @State private var isShowingCancellationConfirmation = false
    @State private var isShowingAttachmentsUploadingAlert = false

    @StateObject private var attachmentsViewModel = FeedbackAttachmentsSectionViewModel()

    /// Signed-out feedback needs an email address to reply to, and can't have attachments.
    private let isSignedIn = SubmitFeedbackView.hasWordPressComAccount()

    @FocusState private var isTextEditorFocused: Bool

    private let textLimit = 500

    var isInputEmpty: Bool {
        text.trim().isEmpty
    }

    var canSubmit: Bool {
        !isInputEmpty && (isSignedIn || isValidReplyEmail)
    }

    /// The feedback endpoint refuses addresses longer than 254 characters.
    private var isValidReplyEmail: Bool {
        let address = email.trim()
        return address.count <= 254 && EmailFormatValidator.validate(string: address)
    }

    var body: some View {
        List {
            form
        }
        .listStyle(.plain)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(SharedStrings.Button.cancel) {
                    if isInputEmpty {
                        dismiss()
                    } else {
                        isShowingCancellationConfirmation = true
                    }
                }
            }

            ToolbarItem(placement: .confirmationAction) {
                if isSubmitting {
                    ProgressView()
                } else {
                    Button(Strings.submit, action: submit)
                        .disabled(!canSubmit)
                }
            }
        }
        .onAppear {
            WPAnalytics.track(.appReviewsOpenedFeedbackScreen, withProperties: ["source": source])
            isTextEditorFocused = true
        }
        .disabled(isSubmitting)
        .confirmationDialog(Strings.cancellationAlertTitle, isPresented: $isShowingCancellationConfirmation) {
            Button(Strings.cancellationAlertContinueEditing, role: .cancel) {}
            Button(Strings.cancellationAlertDiscardFeedbackButton, role: .destructive) {
                dismiss()
            }
        }
        .alert(Strings.attachmentsStillUploadingAlertTitle, isPresented: $isShowingAttachmentsUploadingAlert) {
            Button(SharedStrings.Button.ok) {}
        }
        .onChange(of: isInputEmpty) { _, newValue in
            presentingViewController?.isModalInPresentation = !newValue
        }
        .onChange(of: text) { _, text in
            if text.count > textLimit {
                self.text = String(text.prefix(textLimit))
            }
        }
        .navigationTitle(Strings.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var form: some View {
        Section {
            TextEditor(text: $text)
                .focused($isTextEditorFocused)
                .frame(height: 192)
                .accessibilityLabel(Strings.details)
                .overlay(alignment: .bottomTrailing) {
                    Text(max(0, textLimit - text.count).description)
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(text.count >= textLimit ? .red : .secondary)
                        .background(Color(uiColor: .systemBackground))
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        }
        if !isSignedIn {
            Section {
                TextField(Strings.email, text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
        }
        Section {
            Text(isSignedIn ? Strings.footer : Strings.signedOutFooter)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(4)
        }
        if isSignedIn {
            FeedbackAttachmentsSection(viewModel: attachmentsViewModel)
                .listRowSeparator(.hidden, edges: .bottom)
        }
    }

    private func submit() {
        let attachmentURLs = attachmentsViewModel.attachments.compactMap(\.fileURL)
        guard attachmentURLs.count == attachmentsViewModel.attachments.count else {
            isShowingAttachmentsUploadingAlert = true
            return
        }

        wpAssert(canSubmit)

        isSubmitting = true

        let descriptionPrefix = feedbackPrefix.map { "[\($0)] " } ?? ""
        let message = descriptionPrefix + text.trim()
        let replyEmail = isSignedIn ? nil : email.trim()

        Task {
            do {
                try await Self.send(message: message, email: replyEmail, attachmentURLs: attachmentURLs)
                didSubmitFeedback(with: .success(()))
            } catch {
                didSubmitFeedback(with: .failure(error))
            }
        }
    }

    /// Files the feedback as a WordPress.com support ticket, as the signed-in user when `email` is `nil`.
    private static func send(message: String, email: String?, attachmentURLs: [URL]) async throws {
        let application: FeedbackApplication = AppConfiguration.isJetpack ? .jetpack : .wordpress
        // Without a WordPress.com account, the client sends no credentials, which signed-out feedback requires.
        let api = WordPressDotComClient().api
        if let email {
            let params = SendSignedOutFeedbackParams(message: message, application: application, email: email)
            _ = try await api.supportTickets.sendSignedOutFeedback(params: params)
        } else {
            let params = SendFeedbackParams(message: message, application: application, attachmentURLs: attachmentURLs)
            _ = try await api.supportTickets.sendFeedback(params: params)
        }
    }

    private static func hasWordPressComAccount() -> Bool {
        ContextManager.shared.performQuery { context in
            (try? WPAccount.lookupDefaultWordPressComAccount(in: context)) != nil
        }
    }

    private func didSubmitFeedback(with result: Result<Void, Error>) {
        switch result {
        case .success:
            WPAnalytics.track(.appReviewsSentFeedback, withProperties: ["feedback": text, "source": source])

            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let notice = Notice(title: Strings.successNoticeTitle, message: Strings.successNoticeMessage)
            ActionDispatcherFacade().dispatch(NoticeAction.post(notice))

            dismiss()
        case .failure(let error):
            Loggers.app.error("Submitting feedback failed: \(error)")

            UINotificationFeedbackGenerator().notificationOccurred(.error)
            WPError.showAlert(withTitle: Strings.failureAlertTitle, message: error.localizedDescription)
            isSubmitting = false
        }
    }

    private func dismiss() {
        presentingViewController?.presentingViewController?.dismiss(animated: true)
    }
}

private enum Strings {
    static let submit = NSLocalizedString(
        "submit.feedback.submit.button",
        value: "Submit",
        comment: "The button title for the Submit button in the In-App Feedback screen"
    )
    static let title = NSLocalizedString(
        "submit.feedback.title",
        value: "Feedback",
        comment: "The title for the the In-App Feedback screen"
    )
    static let details = NSLocalizedString(
        "submit.feedback.detailsPlaceholder",
        value: "Details",
        comment: "The section title and or placeholder"
    )
    static let email = NSLocalizedString(
        "submitFeedback.emailPlaceholder",
        value: "Email",
        comment:
            "Placeholder for the email address field on the In-App Feedback screen, shown when the user isn't logged in to WordPress.com"
    )
    static let signedOutFooter = NSLocalizedString(
        "submitFeedback.signedOutFooter",
        value:
            "We'll reply to this email address if we have questions about your feedback. If you need support, please get in touch using the \"Help & Support\" screen.",
        comment: "The footer in the Submit Feedback screen when the user isn't logged in to WordPress.com"
    )
    static let footer = NSLocalizedString(
        "submit.feedback.footer",
        value: "If you need support, please get in touch using the \"Help & Support\" screen",
        comment: "The footer in the Submit Feedback screen to clarify that it's not support"
    )

    static let cancellationAlertTitle = NSLocalizedString(
        "submitFeedback.cancellationAlertTitle",
        value: "Are you sure you want to discard the feedback",
        comment: "Submit feedback screen cancellation confirmation alert title"
    )
    static let cancellationAlertContinueEditing = NSLocalizedString(
        "submitFeedback.cancellationAlertContinueEditing",
        value: "Continue Editing",
        comment: "Submit feedback screen cancellation confirmation alert action"
    )
    static let cancellationAlertDiscardFeedbackButton = NSLocalizedString(
        "submitFeedback.cancellationAlertDiscardFeedbackButton",
        value: "Discard Feedback",
        comment: "Submit feedback screen cancellation confirmation alert action"
    )
    static let attachmentsStillUploadingAlertTitle = NSLocalizedString(
        "submitFeedback.attachmentsStillUploadingAlertTitle",
        value: "Some attachments were not uploaded",
        comment: "Submit feedback screen failure alert title"
    )
    static let failureAlertTitle = NSLocalizedString(
        "submitFeedback.failureAlertTitle",
        value: "Failed to submit feedback",
        comment: "Submit feedback screen failure alert title"
    )
    static let successNoticeTitle = NSLocalizedString(
        "submitFeedback.successNoticeTitle",
        value: "Feedback sent",
        comment: "Submit feedback screen submit fsuccess notice title"
    )
    static let successNoticeMessage = NSLocalizedString(
        "submitFeedback.successNoticeMessage",
        value: "Thank you for helping us improve the app",
        comment: "Submit feedback screen submit success notice messages"
    )
}

#Preview {
    NavigationView {
        SubmitFeedbackView(source: "preview", feedbackPrefix: nil)
    }
}
