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
                    // calls `onSubmit`, so treat a newline as Done instead.
                    TextField(field.placeholder, text: $value, axis: .vertical)
                        .lineLimit(1...4)
                        .submitLabel(.done)
                        .onChange(of: value) { _, newValue in
                            guard newValue.contains(where: \.isNewline) else { return }
                            value = newValue.filter { !$0.isNewline }
                            commitAndDismiss()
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
