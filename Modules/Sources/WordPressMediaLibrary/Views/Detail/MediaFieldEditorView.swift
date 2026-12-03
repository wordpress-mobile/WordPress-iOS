import SwiftUI

struct MediaFieldEditorView: View {
    let field: MediaEditableField
    @State var value: String
    let onCommit: (String) -> Void
    @Environment(\.dismiss) private var dismiss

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
                            onCommit(value)
                            dismiss()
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
                    onCommit(value)
                    dismiss()
                }
            }
        }
        // Commit on back button and swipe-back too, matching the V1 editor's
        // save-on-exit behavior. A cancelled interactive swipe never reaches
        // the disappearance callback, so it neither commits nor loses the
        // typed value. After Done this is a no-op (commitField skips
        // unchanged values).
        .onDisappear {
            onCommit(value)
        }
    }
}
