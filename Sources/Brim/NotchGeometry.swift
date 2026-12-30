import AppKit

/// Where the island lives on a screen: the real notch on notched MacBooks,
/// or the top centre of any other display (drawn in the style picked in Settings).
struct NotchGeometry {
    let hasNotch: Bool
    let notchSize: CGSize
    let centerX: CGFloat
    /// Self-test only: pretend no screen has a notch.
    static var testWithoutNotch = false

    init(screen: NSScreen) {
        let top = screen.safeAreaInsets.top
        if top > 0, !Self.testWithoutNotch, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let width = screen.frame.width - left.width - right.width
            hasNotch = true
            notchSize = CGSize(width: width, height: top)
            centerX = screen.frame.minX + left.width + width / 2
        } else {
            hasNotch = false
            let h = max(NSStatusBar.system.thickness, 24)
            notchSize = CGSize(width: 130, height: h)
            centerX = screen.frame.midX
        }
    }

    /// The first screen is the one with the menu bar in System Settings. `NSScreen.main` is
    /// whichever has the keyboard right now, so the island would jump between monitors.
    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }
}
