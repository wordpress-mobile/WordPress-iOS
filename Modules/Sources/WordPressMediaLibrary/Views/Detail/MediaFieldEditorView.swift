import SwiftUI

struct MediaFieldEditorView: View {
    let field: MediaEditableField
    @State private var value: String
    /// The value this editor last handed to `onCommit`, starting with the
    /// value it opened with.
    @State private var committedValue: String
    let onCommit: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    init(field: MediaEditableField, value: String, onCommit: @escaping (String) -> Void) {
        self.field = field
        _value = State(initialValue: value)
        _committedValue = State(initialValue: value)
        self.onCommit = onCommit
    }

    var body: some View {
        Form {
            Section {
                switch field {
                case .title, .altText:
                    // A vertical field inserts a newline on Return and never
                    // calls `onSubmit`, so a typed newline means Done.
                    TextField(field.placeholder, text: $value, axis: .vertical)
                        .lineLimit(1...4)
                        .submitLabel(.done)
                        .onChange(of: value) { oldValue, newValue in
                            switch SingleLineEdit(from: oldValue, to: newValue) {
                            case .submit(let text):
                                value = text
                                commitAndDismiss()
                            case .replace(let text):
                                value = text
                            case nil:
                                break
                            }
                        }
                case .caption, .description:
                    TextEditor(text: $value)
                        .frame(minHeight: 200)
                }
            } footer: {
                Text(field.hint)
            }
        }
        .navigationTitle(field.localizedTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(Strings.commonDone) {
                    commitAndDismiss()
                }
            }
        }
        // Commit on back button and swipe-back too, matching the V1 editor's
        // save-on-exit behavior. A cancelled interactive swipe never reaches
        // the disappearance callback, so it neither commits nor loses the
        // typed value. Only a changed value is committed here: after Done, or
        // when nothing was typed, committing again would retry a save that
        // just failed.
        .onDisappear {
            guard value != committedValue else { return }
            commit()
        }
    }

    private func commit() {
        committedValue = value
        onCommit(value)
    }

    /// Done always commits, even an unchanged value, so it retries a field
    /// whose last save failed.
    private func commitAndDismiss() {
        commit()
        dismiss()
    }
}

/// How the title and alt text editors handle an edit that adds a line break.
enum SingleLineEdit: Equatable {
    /// The user typed Return. Submit this text, which leaves out that newline.
    case submit(String)
    /// The edit pasted line breaks. Keep editing this text, which has spaces
    /// in their place.
    case replace(String)

    /// Returns nil when the edit added no line break.
    ///
    /// Only the inserted text counts. A title can already contain a newline
    /// (the REST API keeps them), and typing elsewhere in it must neither end
    /// editing nor remove that newline.
    init?(from oldValue: String, to newValue: String) {
        let old = Array(oldValue)
        let new = Array(newValue)
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        let suffix = zip(old[prefix...].reversed(), new[prefix...].reversed())
            .prefix { $0 == $1 }
            .count
        let inserted = new[prefix..<(new.count - suffix)]
        guard let newline = inserted.firstIndex(where: \.isNewline) else { return nil }

        var text = new
        // Return inserts one newline at the end of the inserted text, also
        // when it accepts an autocorrection in the same edit.
        if newline == inserted.indices.last {
            text.remove(at: newline)
            self = .submit(String(text))
        } else {
            text.replaceSubrange(inserted.indices, with: inserted.map { $0.isNewline ? " " : $0 })
            self = .replace(String(text))
        }
    }
}
