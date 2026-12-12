import Combine
import SwiftUI

/// Where the pointer is over the open panel, in the hosting view's coordinates
/// (points from the top-left), fed from the window controller's mouse monitor.
///
/// SwiftUI's own `.onHover` relies on tracking areas, which don't fire reliably in
/// this non-activating panel up in the menu-bar strip, so hover highlights use this.
final class PointerTracker {
    static let shared = PointerTracker()
    let location = CurrentValueSubject<CGPoint?, Never>(nil)
}

private struct PointerHover: ViewModifier {
    @ObservedObject var flag: HoverFlag

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { g in
                let f = g.frame(in: .global)
                Color.clear
                    .onAppear { flag.frame = f; update(PointerTracker.shared.location.value) }
                    .onChange(of: f) { flag.frame = $0; update(PointerTracker.shared.location.value) }
            })
            .onReceive(PointerTracker.shared.location) { update($0) }
            .onDisappear { if flag.on { flag.on = false } }
    }

    private func update(_ p: CGPoint?) {
        let inside = p.map { flag.frame.contains($0) } ?? false
        if inside != flag.on { flag.on = inside }
    }
}

extension View {
    /// Sets `flag.on` the moment the pointer enters or leaves this view.
    func pointerHover(_ flag: HoverFlag) -> some View { modifier(PointerHover(flag: flag)) }
}
