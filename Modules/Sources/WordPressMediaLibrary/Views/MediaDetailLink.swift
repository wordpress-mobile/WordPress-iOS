import SwiftUI

/// Pushes the detail screen for `selection` and clears it on pop.
///
/// Attach it outside the grids: a refresh or a new search query can remove
/// the tapped cell while its detail is still open, and removing a link pops
/// its destination.
struct MediaDetailLink: View {
    @Binding var selection: MediaDetailViewModel?

    var body: some View {
        NavigationLink(
            isActive: Binding(
                get: { selection != nil },
                set: { isActive in
                    if !isActive { selection = nil }
                }
            )
        ) {
            if let selection {
                MediaDetailView(viewModel: selection)
                    .id(ObjectIdentifier(selection))
            }
        } label: {
            EmptyView()
        }
        .hidden()
    }
}
