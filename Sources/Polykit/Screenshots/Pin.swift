import AppKit

/// A screenshot that floats above every window. Drag to move, scroll to resize, double-click or Esc to close.
@MainActor
final class PinPanel: NSPanel {
    private static var open = Set<PinPanel>()
    private let shot: Shot

    static func show(_ shot: Shot) {
        let p = PinPanel(shot)
        open.insert(p)
        p.orderFrontRegardless()
    }

    private init(_ shot: Shot) {
        self.shot = shot
        let area = NSScreen.underPointer.visibleFrame
        let fit = min(1, area.width * 0.6 / shot.size.width, area.height * 0.6 / shot.size.height)
        let size = CGSize(width: shot.size.width * fit, height: shot.size.height * fit)
        super.init(contentRect: CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .floating
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = PinView()
        view.wantsLayer = true
        view.layer?.contents = shot.image
        view.layer?.contentsGravity = .resize
        view.toolTip = "Scroll to resize. Double-click to close."
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: #selector(copyShot), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Close", action: #selector(dismiss), keyEquivalent: "").target = self
        view.menu = menu
        contentView = view
    }

    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { dismiss() } }
    // Seen here because dragging by the background can swallow the view's mouse-up.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.clickCount == 2 { dismiss() } else { super.sendEvent(event) }
    }
    @objc private func copyShot() { Output.copy(shot); HUD.show("Copied", symbol: "doc.on.doc") }
    @objc func dismiss() { orderOut(nil); Self.open.remove(self) }

    override func scrollWheel(with event: NSEvent) {
        let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.004 : event.scrollingDeltaY * 0.04
        let width = min(max(frame.width * (1 + step), 60), shot.size.width * 4)
        let height = width * shot.size.height / shot.size.width
        setFrame(CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height), display: true)
    }

    private final class PinView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}
