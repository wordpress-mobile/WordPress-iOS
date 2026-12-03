import SwiftUI

extension View {
    /// Shows `message` in an alert with an OK button and clears it when the
    /// alert closes.
    func errorAlert(_ title: String, message: Binding<String?>) -> some View {
        alert(
            title,
            isPresented: Binding(
                get: { message.wrappedValue != nil },
                set: { if !$0 { message.wrappedValue = nil } }
            ),
            presenting: message.wrappedValue
        ) { _ in
            Button(Strings.commonOK, role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text($0)
        }
    }
}
