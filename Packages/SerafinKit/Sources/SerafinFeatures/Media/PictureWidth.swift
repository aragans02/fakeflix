import SwiftUI

extension View {
    /// Keeps `width` as wide as the view a picture is drawn in, for asking the server for that size.
    ///
    /// It only ever grows. A picture loaded for a wider view looks right in a narrower one, and a view whose size
    /// depends on its picture would otherwise ask for another each time it loaded one, with no end. On the Mac a new
    /// width also waits until the window has stopped changing size, so a resize loads each picture once and not at
    /// every step.
    func measuresPicture(_ width: Binding<CGFloat>) -> some View {
        modifier(PictureWidth(width: width))
    }
}

private struct PictureWidth: ViewModifier {
    @Binding var width: CGFloat
    #if targetEnvironment(macCatalyst)
        @State private var latest: CGFloat = 0
    #endif

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
            content
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.width.rounded(.up)
                } action: { new in
                    if width == 0 { width = new }
                    if new > max(width, latest) { latest = new }
                }
                .task(id: latest) {
                    guard latest > width else { return }
                    try? await Task.sleep(for: .milliseconds(350))
                    if !Task.isCancelled, latest > width { width = latest }
                }
        #else
            content.onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: { new in
                if new > width { width = new }
            }
        #endif
    }
}
