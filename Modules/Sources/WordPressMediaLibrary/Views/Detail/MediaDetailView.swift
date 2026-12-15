import SwiftUI
import UniformTypeIdentifiers
import WordPressAPI

struct MediaDetailView: View {
    @StateObject var viewModel: MediaDetailViewModel
    @State private var isConfirmingDelete = false
    @State private var editingField: MediaEditableField?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                EmptyView()
            } header: {
                MediaPreviewHeader(display: viewModel.display)
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .textCase(nil)
            }

            editableFieldsSection

            metadataSection
        }
        .accessibilityIdentifier("media-detail")
        .background(fieldEditorLink)
        .navigationTitle(viewModel.displayValue(for: .title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { detailToolbar }
        .errorAlert(Strings.detailUnableToDeleteTitle, message: $viewModel.deleteErrorMessage)
        .errorAlert(Strings.detailUnableToShareTitle, message: $viewModel.shareErrorMessage)
        .alert(Strings.detailDeleteConfirmation, isPresented: $isConfirmingDelete) {
            Button(Strings.detailDeleteAction, role: .destructive) {
                Task { await viewModel.delete() }
            }
            Button(Strings.commonCancel, role: .cancel) {}
        }
        .overlay(alignment: .topTrailing) {
            // The Share button is a toolbar item that UIKit renders as a bar
            // button item, so it has no SwiftUI view to anchor the iPad popover
            // to. This anchor sits just below it, at the trailing end of the
            // navigation bar.
            ShareSheetPresenter(
                payload: viewModel.sharePayload,
                permittedArrowDirections: .up,
                onPresent: { viewModel.shareSheetDidPresent() },
                onDismiss: { payload, completed in
                    viewModel.reportShareDismissed(payload, completed: completed)
                }
            )
            .frame(width: 44, height: 1)
            .padding(.trailing, 8)
            .accessibilityHidden(true)
        }
        .sheet(item: $viewModel.presentedWebPage) { page in
            MediaWebPageSheet(makeWebPage: { viewModel.makeWebPageController(for: page) })
                .ignoresSafeArea()
        }
        .onChange(of: viewModel.shouldPop) { _, shouldPop in
            if shouldPop { dismiss() }
        }
        .task { viewModel.onAppear() }
        // The in-flight guards keep anything from covering this screen while
        // a share prepares, so disappearance means a real pop (or a tab
        // switch, which is an acceptable reason to cancel too). Besides
        // cancelling, the VM releases a share payload whose sheet never
        // presented, closing the pop-during-download temp-file leak.
        .onDisappear { viewModel.viewDidDisappear() }
    }

    @ViewBuilder private var editableFieldsSection: some View {
        Section {
            ForEach(viewModel.visibleEditableFields, id: \.self) { field in
                editableRow(for: field)
            }
        }
    }

    @ViewBuilder private func editableRow(for field: MediaEditableField) -> some View {
        if viewModel.isEditable(field) {
            // A button with its own chevron instead of a NavigationLink: the
            // editor's commit starts a save, which makes this row read-only
            // while the editor is still open, and removing a link pops its
            // destination. `fieldEditorLink`, outside the rows, pushes instead.
            Button {
                editingField = field
            } label: {
                HStack(spacing: 8) {
                    // Full width so a value that wraps below the title (e.g. a
                    // long alt text) doesn't pull the chevron in from the
                    // trailing edge.
                    LabeledContent(field.localizedTitle, value: viewModel.displayValue(for: field))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(field.localizedTitle)
            .accessibilityValue(viewModel.displayValue(for: field))
            .accessibilityIdentifier("media-detail-title", isEnabled: field == .title)
        } else {
            LabeledContent(field.localizedTitle, value: viewModel.displayValue(for: field))
                .foregroundStyle(.secondary)
        }
    }

    private var fieldEditorLink: some View {
        NavigationLink(
            isActive: Binding(
                get: { editingField != nil },
                set: { isActive in
                    if !isActive { editingField = nil }
                }
            )
        ) {
            if let editingField {
                MediaFieldEditorView(
                    field: editingField,
                    value: viewModel.displayValue(for: editingField),
                    onCommit: { [weak viewModel] newValue in
                        viewModel?.commitField(editingField, value: newValue)
                    }
                )
                .id(editingField)
            }
        } label: {
            EmptyView()
        }
        .hidden()
    }

    @ViewBuilder private var metadataSection: some View {
        Section {
            if !viewModel.display.sourceUrl.isEmpty {
                // Custom HStack — `LabeledContent` collapses to a vertical
                // stack when its trailing content has tap behaviour, so the
                // label-on-top / value-below layout we got with Button or
                // Link in the trailing slot doesn't match V1. Manual HStack
                // gives label-on-left + truncated-link-on-right reliably.
                HStack(spacing: 8) {
                    Text(Strings.detailMetadataURL)
                    Text(viewModel.display.sourceUrl)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        // Dimmed while an operation is in flight; the VM
                        // guard in `openSourceURL` is the functional gate.
                        .foregroundStyle(
                            viewModel.isAnyOperationInFlight ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint)
                        )
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .contentShape(Rectangle())
                .onTapGesture { viewModel.openSourceURL() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isLink)
                .accessibilityAction { viewModel.openSourceURL() }
            }
            LabeledContent(Strings.detailMetadataFileName, value: fileName)
            LabeledContent(Strings.detailMetadataFileType, value: fileType)
            if let size = fileSizeString {
                LabeledContent(Strings.detailMetadataFileSize, value: size)
                    .accessibilityIdentifier("media-detail-file-size")
            }
            if let dims = dimensionsString {
                LabeledContent(Strings.detailMetadataDimensions, value: dims)
                    .accessibilityIdentifier("media-detail-dimensions")
            }
            LabeledContent(Strings.detailMetadataUploaded, value: uploadedString)
            LabeledContent(Strings.detailMetadataMimeType, value: viewModel.display.mimeType.nonEmptyOr("—"))
        } footer: {
            // The ID goes in as a string: a numeric placeholder is formatted
            // with the locale's digit grouping ("ID 1,305").
            Text(String.localizedStringWithFormat(Strings.detailIdFooter, String(viewModel.display.id)))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 20)
        }
    }

    @ToolbarContentBuilder private var detailToolbar: some ToolbarContent {
        if viewModel.capabilities.supportsDeletion {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isConfirmingDelete = true
                } label: {
                    Image(systemName: "trash").accessibilityLabel(Strings.detailDeleteAction)
                }
                .disabled(!viewModel.isTrashEnabled)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if viewModel.isSharing {
                // The spinner replaces the share button while the download
                // prepares; tapping it cancels the share.
                Button {
                    viewModel.cancelShare()
                } label: {
                    ProgressView()
                }
                .accessibilityLabel(Strings.detailShareCancelAccessibility)
            } else {
                Button {
                    viewModel.share()
                } label: {
                    Image(systemName: "square.and.arrow.up").accessibilityLabel(Strings.commonShare)
                }
                .disabled(!viewModel.isShareEnabled)
            }
        }
    }

    private var fileName: String {
        URL(string: viewModel.display.sourceUrl)?.lastPathComponent.nonEmptyOr("—") ?? "—"
    }

    private var fileType: String {
        let urlExt = URL(string: viewModel.display.sourceUrl)?.pathExtension ?? ""
        if !urlExt.isEmpty { return urlExt.uppercased() }
        if let mimeExt = UTType(mimeType: viewModel.display.mimeType)?.preferredFilenameExtension {
            return mimeExt.uppercased()
        }
        return "—"
    }

    private var fileSizeString: String? {
        guard let payload = viewModel.display.detailsPayload else {
            return nil
        }
        let bytes: UInt64 = {
            switch payload {
            case .image(let d): return d.fileSize
            case .video(let d): return d.fileSize
            case .audio(let d): return d.fileSize
            case .document(let d): return d.fileSize
            }
        }()
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private var dimensionsString: String? {
        guard let payload = viewModel.display.detailsPayload else {
            return nil
        }
        switch payload {
        case .image(let d): return "\(d.width) × \(d.height)"
        case .video(let d): return "\(d.width) × \(d.height)"
        case .audio, .document: return nil
        }
    }

    private var uploadedString: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: viewModel.display.dateGmt)
    }
}

private extension String {
    func nonEmptyOr(_ fallback: String) -> String { isEmpty ? fallback : self }
}
