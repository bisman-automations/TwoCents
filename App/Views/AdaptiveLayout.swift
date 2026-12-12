import SwiftUI

// Layout helpers for iPad and iPhone Duo. The app never reads the screen size or the
// device type: it adapts to the space its window actually has, which changes when an
// iPhone Duo folds or unfolds, or an iPad app is resized in Split View or Stage Manager.

extension View {
    /// Keeps list and form content to a comfortable reading width on wide windows (an
    /// iPad, an unfolded iPhone Duo) by centering it with side margins. Narrow windows
    /// keep the standard margins.
    func readableContentWidth(_ maxWidth: CGFloat = 720) -> some View {
        modifier(ReadableContentWidth(maxWidth: maxWidth))
    }
}

private struct ReadableContentWidth: ViewModifier {
    let maxWidth: CGFloat
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        let margin = max((width - maxWidth) / 2, 0)
        content
            .contentMargins(.horizontal, margin, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
