import AppKit
import Combine
import SwiftUI

/// Borderless, non-activating panel that sits above the menu bar on every Space.
final class NotchPanel: NSPanel {
    /// Gets every scroll first, in content coordinates measured from the top-left.
    /// (SwiftUI's own views swallow scrolls before they reach the hosting view.)
    var scrollHandler: ((CGPoint, NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let content = contentView, let handler = scrollHandler {
            // An event with no window carries screen coordinates.
            let inWindow = event.window == nil ? convertPoint(fromScreen: event.locationInWindow) : event.locationInWindow
            let local = content.convert(inWindow, from: nil)
            let point = CGPoint(x: local.x, y: content.isFlipped ? local.y : content.bounds.height - local.y)
            if handler(point, event) { return }
        }
        super.sendEvent(event)
    }

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isFloatingPanel = true
        // Must come AFTER isFloatingPanel, which silently resets the level to .floating
        // (below the menu bar, so the top strip of the panel was hidden and unclickable).
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Let the window sit inside the menu-bar area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    /// Gets first pick of scroll events: (point from the top-left, event) -> used?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

}

final class NotchWindowController {
    private let vm: NotchViewModel
    private(set) var panel: NotchPanel?
    private var screen: NSScreen?
    private var centerX: CGFloat = 0
    private var monitors: [Any] = []
    private var dragPoll: Timer?
    private var collapseWork: DispatchWorkItem?
    private var openWork: DispatchWorkItem?
    private var bag = Set<AnyCancellable>()
    private var lastPoint = NSPoint.zero
    /// The open size the window was last sized for.
    private var laidOutSize = CGSize.zero
    private var wasPressed = false
    /// Whether the current mouse press began inside the open panel (a click or
    /// scroll there, not a drag coming in from outside).
    private var pressBeganInside = false

    init(vm: NotchViewModel) {
        self.vm = vm
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.rebuild() }
        vm.$isExpanded
            .sink { [weak self] expanded in self?.panel?.ignoresMouseEvents = !expanded }
            .store(in: &bag)
        vm.isPointerInside = { [weak self] in
            guard let self else { return false }
            return self.shapeRect(vm.expandedSize).insetBy(dx: -14, dy: -14).contains(self.lastPoint)
        }
        vm.releaseKeyboard = { [weak self] in
            guard let p = self?.panel, p.isKeyWindow else { return }
            // Going away for a moment hands the keyboard back to the window that had it.
            p.makeFirstResponder(nil)
            p.orderOut(nil)
            p.orderFrontRegardless()
        }
        // Clicked into another window: the command bar isn't wanted any more.
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] n in
            guard let p = self?.panel, n.object as? NSPanel === p, vm.command.isOpen else { return }
            // Only just opened: that's the last time it was closed still echoing, not a click.
            if Date().timeIntervalSince(vm.command.opened) < 1 { DispatchQueue.main.async { if vm.command.isOpen { p.makeKey() } } } else { vm.closeCommandBar() }
        }
        rebuild()
        // Panel size changed in Settings, or a tab came or went: resize the window to fit.
        vm.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self, self.vm.expandedSize != self.laidOutSize else { return }
                self.rebuild()
            }
            .store(in: &bag)
        if !SelfTest.isActive { installMonitors() }
        SelfTest.hover = { [weak self] p, pressed in self?.handleMouse(at: p, pressed: pressed) }
        SelfTest.screenTop = { [weak self] in
            guard let self, let s = self.screen else { return .zero }
            return NSPoint(x: self.centerX, y: s.frame.maxY)
        }
    }

    private func rebuild() {
        guard let s = NotchGeometry.preferredScreen() else { return }
        screen = s
        let geo = NotchGeometry(screen: s)
        vm.apply(geo)
        centerX = geo.centerX

        laidOutSize = vm.expandedSize
        // Room for the shadow, and for the bounce past the final size.
        let canvas = CGSize(width: vm.expandedSize.width + 84, height: vm.expandedSize.height + 60)
        let frame = NSRect(x: centerX - canvas.width / 2, y: s.frame.maxY - canvas.height,
                           width: canvas.width, height: canvas.height)
        if panel == nil {
            let p = NotchPanel(frame: frame)
            let host = FirstMouseHostingView(rootView: NotchRootView(vm: vm))
            p.scrollHandler = { [weak self] point, e in
                guard let vm = self?.vm else { return false }
                return vm.handleScroll(at: point, deltaX: e.scrollingDeltaX, deltaY: e.scrollingDeltaY,
                                       began: e.phase.contains(.began) || e.phase.contains(.mayBegin),
                                       ended: e.phase.contains(.ended) || e.phase.contains(.cancelled),
                                       momentum: !e.momentumPhase.isEmpty)
            }
            if #available(macOS 13.0, *) { host.sizingOptions = [] }
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            p.contentView = host
            panel = p
        }
        panel?.setFrame(frame, display: true)
        panel?.ignoresMouseEvents = !vm.isExpanded
        panel?.orderFrontRegardless()
    }

    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.handleMouse() }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handleMouse(); return e }) {
            monitors.append(l)
        }
        // File drags from Finder don't always surface as global events, so poll
        // lightly, and only while a mouse button is held.
        dragPoll = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            guard let self else { return }
            if NSEvent.pressedMouseButtons & 1 != 0 || self.wasPressed { self.handleMouse() }
        }
        dragPoll?.tolerance = 0.05
    }

    private var collapsedHoverRect: NSRect {
        var r = shapeRect(vm.collapsedSize).insetBy(dx: -8, dy: 0)
        r.origin.y -= 6
        r.size.height += 8 + vm.topGap // up to the very edge of the screen
        return r
    }

    /// True while a text field in the panel has the keyboard.
    private var isEditingText: Bool {
        guard let panel, panel.isKeyWindow else { return false }
        return panel.firstResponder is NSTextView
    }

    private func shapeRect(_ size: CGSize) -> NSRect {
        guard let s = screen else { return .zero }
        return NSRect(x: centerX - size.width / 2, y: s.frame.maxY - vm.topGap - size.height, width: size.width, height: size.height)
    }

    private func handleMouse() { handleMouse(at: NSEvent.mouseLocation) }

    /// Hover logic, given a point in screen coordinates (separate so the self-test can drive it).
    func handleMouse(at p: NSPoint, pressed: Bool = NSEvent.pressedMouseButtons & 1 != 0) {
        lastPoint = p
        publishPointer(p)
        let openRect = shapeRect(vm.expandedSize).insetBy(dx: -14, dy: -14)
        if pressed && !wasPressed { pressBeganInside = vm.isExpanded && openRect.contains(p) }
        if !pressed && wasPressed {
            // Mouse released: a drag that wasn't dropped on a zone is over.
            vm.isDragging = false
            vm.hoveredZone = nil
        }
        wasPressed = pressed
        let draggingIn = pressed && !pressBeganInside

        if vm.isExpanded {
            let r = openRect
            if r.contains(p) {
                if draggingIn && !vm.isDragging { vm.isDragging = true }
                collapseWork?.cancel()
                collapseWork = nil
            } else if collapseWork == nil {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.collapseWork = nil
                    if self.isEditingText || self.vm.command.isOpen { return } // typing a reminder: stay open
                    if self.vm.heldOpenUntil > Date() { return }
                    if !self.shapeRect(self.vm.expandedSize).insetBy(dx: -14, dy: -14).contains(self.lastPoint) {
                        self.vm.collapse()
                        self.panel?.makeFirstResponder(nil)
                    }
                }
                collapseWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            }
        } else {
            let r = collapsedHoverRect
            if r.contains(p) {
                let delay = Settings.shared.openDelay.seconds
                if draggingIn || delay == 0 {
                    openWork?.cancel(); openWork = nil
                    if draggingIn { vm.isDragging = true }
                    vm.expand()
                } else if openWork == nil {
                    // Open only if the pointer is still on the notch after the delay.
                    let work = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.openWork = nil
                        if self.collapsedHoverRect.contains(self.lastPoint) { self.vm.expand() }
                    }
                    openWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                }
            } else {
                openWork?.cancel(); openWork = nil
            }
        }
    }
}

extension NotchWindowController {
    /// Hands the pointer, in the hosting view's top-left coordinates, to the hover highlights.
    fileprivate func publishPointer(_ p: NSPoint) {
        let tracker = PointerTracker.shared.location
        guard vm.isExpanded, let panel, let content = panel.contentView else {
            if tracker.value != nil { tracker.send(nil) }
            return
        }
        let local = content.convert(panel.convertPoint(fromScreen: p), from: nil)
        let point = CGPoint(x: local.x, y: content.isFlipped ? local.y : content.bounds.height - local.y)
        if tracker.value != point { tracker.send(point) }
    }
}
