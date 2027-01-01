import AppKit
import ScreenCaptureKit

/// A captured image together with how many pixels make one point.
struct Shot {
    let image: CGImage
    let scale: CGFloat
    var size: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }
}

@MainActor
final class Capture {
    private var overlays: [OverlayPanel] = []
    private var busy = false

    func run(_ action: Action) async -> Shot? {
        guard !busy else { return nil }
        guard CGPreflightScreenCaptureAccess() else {
            askForPermission()
            return nil
        }
        busy = true
        defer { busy = false }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            switch action {
            case .screen:
                return try await shoot(screen: .underPointer, content)
            case .window:
                guard let id = await pickWindow(), let window = content.windows.first(where: { $0.windowID == id }) else { return nil }
                return try await shoot(SCContentFilter(desktopIndependentWindow: window), ignoreShadows: true)
            default:
                // Freeze every screen first, so menus and tooltips stay in the picture.
                var frozen: [(NSScreen, Shot)] = []
                for screen in NSScreen.screens {
                    if let shot = try await shoot(screen: screen, content) { frozen.append((screen, shot)) }
                }
                guard !frozen.isEmpty else { return nil }
                return await pickArea(frozen)
            }
        } catch {
            HUD.show("Capture failed: \(error.localizedDescription)", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    private func shoot(screen: NSScreen, _ content: SCShareableContent) async throws -> Shot? {
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { return nil }
        return try await shoot(SCContentFilter(display: display, excludingWindows: []))
    }

    private func shoot(_ filter: SCContentFilter, ignoreShadows: Bool = false) async throws -> Shot {
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.showsCursor = Settings.showsPointer
        config.ignoreShadowsSingleWindow = ignoreShadows
        return Shot(image: try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config), scale: scale)
    }

    private var asked = false

    /// The first time, macOS shows its own question, so this adds only a hint. After that the switch is probably on,
    /// but macOS gives the permission only to a newly started app. So this offers a restart.
    private func askForPermission() {
        guard asked else {
            asked = true
            CGRequestScreenCaptureAccess()
            HUD.show("Turn on Polykit under Screen Recording", symbol: "lock")
            return
        }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Polykit can't see the screen yet"
        alert.informativeText = """
            If Polykit is on under Screen Recording, restart it.

            If it still doesn't work after that, select Polykit in the list, remove it with −, and take a screenshot again.
            """
        alert.addButton(withTitle: "Restart Polykit")
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: Restart.now()
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        default: break
        }
    }

    // MARK: Picking

    private func pickArea(_ frozen: [(NSScreen, Shot)]) async -> Shot? {
        await withCheckedContinuation { done in
            var finished = false
            show(frozen.map { screen, shot in
                let view = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size), frozen: shot.image, windows: [])
                view.onFinish = { [weak self] result in
                    guard !finished else { return }
                    finished = true
                    self?.hide()
                    guard case .area(let r)? = result else { return done.resume(returning: nil) }
                    let k = CGFloat(shot.image.width) / screen.frame.width
                    let pixels = CGRect(x: r.minX * k, y: (screen.frame.height - r.maxY) * k, width: r.width * k, height: r.height * k).integral
                    done.resume(returning: shot.image.cropping(to: pixels).map { Shot(image: $0, scale: k) })
                }
                return (screen, view)
            })
        }
    }

    private func pickWindow() async -> CGWindowID? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows: [(CGWindowID, CGRect)] = list.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == 0, let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: dict),
                  r.width > 40, r.height > 40, info[kCGWindowAlpha as String] as? Double != 0 else { return nil }
            return (id, r)
        }
        return await withCheckedContinuation { done in
            var finished = false
            show(NSScreen.screens.map { screen in
                let origin = CGDisplayBounds(screen.displayID).origin
                let local = windows.map { id, r in
                    (id, CGRect(x: r.minX - origin.x, y: screen.frame.height - (r.maxY - origin.y), width: r.width, height: r.height))
                }
                let view = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size), frozen: nil, windows: local)
                view.onFinish = { [weak self] result in
                    guard !finished else { return }
                    finished = true
                    self?.hide()
                    if case .window(let id)? = result { done.resume(returning: id) } else { done.resume(returning: nil) }
                }
                return (screen, view)
            })
        }
    }

    private func show(_ items: [(NSScreen, OverlayView)]) {
        for (screen, view) in items {
            let p = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isReleasedWhenClosed = false
            p.level = .screenSaver
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.animationBehavior = .none
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.acceptsMouseMovedEvents = true
            // Set explicitly, or clicks fall through where the overlay is fully clear.
            p.ignoresMouseEvents = false
            p.contentView = view
            p.makeFirstResponder(view)
            p.setFrame(screen.frame, display: true)
            p.orderFrontRegardless()
            overlays.append(p)
        }
        (overlays.first { $0.frame.contains(NSEvent.mouseLocation) } ?? overlays.first)?.makeKey()
        NSCursor.crosshair.set()
    }

    private func hide() {
        overlays.forEach { $0.orderOut(nil); $0.contentView = nil }
        overlays = []
        NSCursor.arrow.set()
    }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class OverlayView: NSView {
    enum Result { case area(CGRect), window(CGWindowID) }
    var onFinish: ((Result?) -> Void)?

    private let windows: [(CGWindowID, CGRect)]
    private let choosesWindow: Bool
    private let dim = CAShapeLayer()
    private let border = CAShapeLayer()
    private let badge = CATextLayer()
    private var start: CGPoint?
    private var selection: CGRect = .zero
    private var hovered: CGWindowID?

    init(frame: CGRect, frozen: CGImage?, windows: [(CGWindowID, CGRect)]) {
        self.windows = windows
        choosesWindow = frozen == nil
        super.init(frame: frame)
        wantsLayer = true
        let picture = CALayer()
        picture.frame = bounds
        picture.contents = frozen
        dim.fillRule = .evenOdd
        dim.fillColor = NSColor.black.withAlphaComponent(0.35).cgColor
        border.fillColor = nil
        border.strokeColor = NSColor.white.cgColor
        border.lineWidth = 1
        badge.fontSize = 12
        badge.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        badge.alignmentMode = .center
        badge.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
        badge.cornerRadius = 4
        badge.contentsScale = 2
        badge.isHidden = true
        for l in [picture, dim, border, badge] { layer?.addSublayer(l) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .mouseEnteredAndExited, .cursorUpdate], owner: self))
        update(.zero)
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    private func update(_ rect: CGRect) {
        selection = rect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        path.addRect(bounds)
        if !rect.isEmpty { path.addRect(rect) }
        dim.path = path
        border.path = rect.isEmpty ? nil : CGPath(rect: rect, transform: nil)
        badge.isHidden = rect.isEmpty || choosesWindow
        badge.string = "\(Int(rect.width)) × \(Int(rect.height))"
        let y = rect.minY > 28 ? rect.minY - 24 : rect.minY + 6
        badge.frame = CGRect(x: min(max(rect.maxX - 92, 4), bounds.width - 96), y: y, width: 92, height: 18)
        CATransaction.commit()
    }

    private func hover(_ p: CGPoint) {
        guard choosesWindow else { return }
        let hit = windows.first { $0.1.contains(p) }
        hovered = hit?.0
        update(hit?.1.intersection(bounds) ?? .zero)
    }

    override func mouseEntered(with event: NSEvent) { window?.makeKey() }
    override func mouseExited(with event: NSEvent) {
        guard choosesWindow else { return }
        hovered = nil
        update(.zero)
    }
    override func mouseMoved(with event: NSEvent) { hover(event.locationInWindow) }

    override func mouseDown(with event: NSEvent) {
        if choosesWindow { hover(event.locationInWindow) } else { start = event.locationInWindow }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, !choosesWindow else { return }
        let p = event.locationInWindow
        var w = p.x - start.x, h = p.y - start.y
        if event.modifierFlags.contains(.shift) {
            let side = max(abs(w), abs(h))
            w = w < 0 ? -side : side
            h = h < 0 ? -side : side
        }
        update(CGRect(x: start.x, y: start.y, width: w, height: h).standardized.intersection(bounds))
    }

    override func mouseUp(with event: NSEvent) {
        if choosesWindow {
            onFinish?(hovered.map { .window($0) })
        } else if selection.width >= 3, selection.height >= 3 {
            onFinish?(.area(selection))
        } else {
            start = nil
            update(.zero)
        }
    }

    override func rightMouseDown(with event: NSEvent) { onFinish?(nil) }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onFinish?(nil) } }
}
