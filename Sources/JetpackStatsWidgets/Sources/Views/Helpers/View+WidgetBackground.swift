import SwiftUI
import WidgetKit

extension View {
    func removableWidgetBackground(_ backgroundView: some View = EmptyView()) -> some View {
        containerBackground(for: .widget) {
            backgroundView
        }
    }
}
