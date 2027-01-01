import AppKit
import UniformTypeIdentifiers

@MainActor
final class Editor: NSObject, NSWindowDelegate {
    private static var open = Set<Editor>()

    private let canvas: Canvas
    private let window: EditorWindow
    private let scroll = NSScrollView()
    private let status = Theme.label("", 12, .regular, .secondaryLabelColor)
    private let zoomLabel = Theme.label("100%", 12, .medium)
    private var toolButtons: [Tool: IconButton] = [:]
    private var sizeButtons: [(size: CGFloat, button: IconButton)] = []
    private var outputButtons: [NSButton] = []
    private var undoButton: IconButton!
    private var redoButton: IconButton!
    private var swatches: [Swatch] = []
    private var checking = false
    private var savedFile: URL?
    /// True until the person zooms. While it is, the picture follows the window size.
    private var fits = true

    /// `isNew` is true right after a capture, when the result may also be copied automatically.
    @discardableResult
    static func show(_ shot: Shot, isNew: Bool) -> Editor {
        let editor = Editor(shot)
        open.insert(editor)
        placeAll()
        editor.bringForward()
        let copies = isNew && Settings.autoCopy, saves = isNew && Settings.autoSave
        let deliver = {
            guard copies || saves, let shot = editor.result() else { return }
            editor.savedFile = Output.deliver(shot, copy: copies, save: saves)
        }
        if Settings.autoHide { editor.hideSecrets(quiet: true, then: deliver) } else { deliver() }
        return editor
    }

    // MARK: Staying in reach

    /// In front: floats over other apps and needs no Dock icon. Otherwise it is a normal window, and the app shows
    /// in the Dock and in ⌘Tab while an editor is open, so a covered editor can be found again.
    static func placeAll() {
        let policy: NSApplication.ActivationPolicy = open.isEmpty || Settings.editorInFront ? .accessory : .regular
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        for e in open { e.window.level = Settings.editorInFront ? .floating : .normal }
    }

    private func bringForward() {
        // A floating editor works without making Polykit the active app, and asking for that can cost it the keyboard.
        if !Settings.editorInFront { NSApp.activate() }
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    /// Takes open editors off the screen, so the next screenshot shows what is behind them.
    static func hideForCapture() -> [Editor] {
        let visible = open.filter { $0.window.isVisible && !$0.window.isMiniaturized }
            .sorted { $0.window.orderedIndex > $1.window.orderedIndex }
        visible.forEach { $0.window.orderOut(nil) }
        return visible
    }

    static func showAgain(_ editors: [Editor]) { editors.forEach { $0.window.orderFrontRegardless() } }

    init(_ shot: Shot) {
        canvas = Canvas(shot)
        let area = NSScreen.underPointer.visibleFrame
        let bar: CGFloat = 46, edge = Self.margin * 2
        let size = CGSize(width: min(max(shot.size.width + edge, 800), area.width * 0.9),
                          height: min(max(shot.size.height + edge, 260) + bar * 2, area.height * 0.88))
        // Non-activating: it takes key presses at once, even if macOS keeps another app active.
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel]
        window = EditorWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.minSize = CGSize(width: 800, height: 320)
        window.titlebarAppearsTransparent = true
        window.title = "\(shot.image.width) × \(shot.image.height)"

        let clip = CenteringClipView()
        clip.drawsBackground = false
        scroll.contentView = clip
        scroll.documentView = canvas
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.1
        scroll.maxMagnification = 8
        scroll.backgroundColor = .underPageBackgroundColor

        let top = makeDrawingBar(), bottom = makeOutputBar()
        let content = NSView()
        for v in [top, scroll, bottom] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
            v.leadingAnchor.constraint(equalTo: content.leadingAnchor).isActive = true
            v.trailingAnchor.constraint(equalTo: content.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor),
            top.heightAnchor.constraint(equalToConstant: bar),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor),
            bottom.heightAnchor.constraint(equalToConstant: bar),
            bottom.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.setContentSize(size)
        window.setFrameOrigin(CGPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        content.layoutSubtreeIfNeeded()
        fit()

        canvas.onCopy = { [weak self] in self?.copyImage() }
        canvas.onDone = { [weak self] in self?.done() }
        canvas.onResize = { [weak self] in self?.fit() }
        canvas.onChange = { [weak self] in self?.updateUndo() }
        canvas.onKey = { [weak self] key in
            guard let self else { return false }
            if let i = Int(key), self.sizeButtons.indices.contains(i - 1) {
                self.choose(size: self.sizeButtons[i - 1].size)
                return true
            }
            guard let tool = Tool.allCases.first(where: { $0.key == key }) else { return false }
            self.choose(tool)
            return true
        }
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(pinched), name: NSScrollView.didEndLiveMagnifyNotification, object: scroll)
        choose(.arrow)
        let color = UserDefaults.standard.string(forKey: "editorColor")
        choose((Self.colors.first { $0.0 == color } ?? Self.colors[0]).1)
        let saved = CGFloat(UserDefaults.standard.double(forKey: "editorSize"))
        choose(size: sizeButtons.contains { $0.size == saved } ? saved : 1)
        updateUndo()
    }

    var contentView: NSView { window.contentView! }
    var testCanvas: Canvas { canvas }
    var testWindow: NSWindow { window }

    // MARK: Zoom

    private static let margin: CGFloat = 24

    private func fit() {
        fits = true
        let room = scroll.contentSize, size = canvas.frame.size, edge = Self.margin * 2
        zoom(min(1, (room.width - edge) / size.width, (room.height - edge) / size.height))
    }

    private func zoom(_ value: CGFloat) {
        let middle = canvas.visibleRect
        scroll.setMagnification(min(max(value, scroll.minMagnification), scroll.maxMagnification), centeredAt: CGPoint(x: middle.midX, y: middle.midY))
        pinchedLabel()
    }

    private func pinchedLabel() { zoomLabel.stringValue = "\(Int((scroll.magnification * 100).rounded()))%" }
    @objc private func pinched() { fits = false; pinchedLabel() }
    @objc func zoomIn(_ sender: Any?) { fits = false; zoom(scroll.magnification * 1.25) }
    @objc func zoomOut(_ sender: Any?) { fits = false; zoom(scroll.magnification / 1.25) }
    @objc func zoomFit(_ sender: Any?) { fit() }
    func windowDidResize(_ notification: Notification) { if fits { fit() } }

    // MARK: Bars

    /// Above the picture: what to draw, and how it looks.
    private func makeDrawingBar() -> NSView {
        let tools = Tool.allCases.map { tool in
            let b = IconButton(tool.symbol, "\(tool.title) (\(tool.key.uppercased()))", size: 28) { [weak self] in
                guard let self else { return }
                self.choose(tool)
                self.window.makeFirstResponder(self.canvas)
            }
            b.radius = 7
            toolButtons[tool] = b
            return b
        }
        let group = Theme.row(tools, spacing: 2)
        for tool in [Tool.select, .step, .hide] { group.setCustomSpacing(10, after: toolButtons[tool]!) }

        swatches = Self.colors.map { name, color in
            Swatch(name, color) { [weak self] in self?.choose(color) }
        }
        sizeButtons = [("Small", 0.65, 5.0), ("Medium", 1, 8), ("Large", 1.7, 12)].enumerated().map { i, s in
            let b = IconButton("circle.fill", "\(s.0) (\(i + 1))", size: 28, symbolSize: s.2) { [weak self] in self?.choose(size: s.1) }
            b.radius = 7
            return (s.1, b)
        }
        let bar = Theme.row([Card(group, 3, 3, radius: 9), Theme.spacer(), Theme.row(swatches, spacing: 2),
                             Card(Theme.row(sizeButtons.map(\.button), spacing: 2), 3, 3, radius: 9)], spacing: 12)
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 4, right: 12)
        return bar
    }

    /// Below the picture: undo, zoom, and what to do with the result.
    private func makeOutputBar() -> NSView {
        undoButton = IconButton("arrow.uturn.backward", "Undo (⌘Z)") { [weak self] in self?.canvas.undo(nil) }
        redoButton = IconButton("arrow.uturn.forward", "Redo (⇧⌘Z)") { [weak self] in self?.canvas.redo(nil) }
        zoomLabel.alignment = .center
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let zoom = [
            IconButton("minus.magnifyingglass", "Zoom out (⌘−)") { [weak self] in self?.zoomOut(nil) },
            SoftButton(zoomLabel, label: "Fit to window", tip: "Fit to window (⌘0)", top: 6, side: 2) { [weak self] in self?.fit() },
            IconButton("plus.magnifyingglass", "Zoom in (⌘=)") { [weak self] in self?.zoomIn(nil) },
        ]
        let finish = SoftButton(Theme.label("Copy & Close", 13, .semibold, Theme.onBrand), label: "Copy and close", tip: "Copy and close (↩)", top: 6, side: 14) { [weak self] in self?.done() }
        finish.fill = Theme.brand
        let actions: [NSButton] = [
            IconButton("eye.slash", "Cover emails, phone numbers and keys") { [weak self] in self?.hideTapped() },
            IconButton("text.viewfinder", "Copy the text in this image") { [weak self] in self?.copyText() },
            IconButton("pin", "Pin on top of all windows") { [weak self] in self?.pin() },
            IconButton("square.and.arrow.down", "Save to \(Settings.saveFolder.lastPathComponent) (⌘S)") { [weak self] in self?.saveDocument(nil) },
            IconButton("doc.on.doc", "Copy and keep editing (⌘C)") { [weak self] in self?.copyImage() },
        ]
        outputButtons = actions + [finish]
        let bar = Theme.row([undoButton, redoButton] + zoom + [status, Theme.spacer()] + outputButtons, spacing: 4)
        bar.setCustomSpacing(12, after: redoButton)
        bar.setCustomSpacing(12, after: zoom.last!)
        bar.setCustomSpacing(10, after: actions.last!)
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        return bar
    }

    private func say(_ text: String) { status.stringValue = text }

    private func updateUndo() {
        undoButton.isEnabled = canvas.canUndo
        redoButton.isEnabled = canvas.canRedo
    }

    private static let colors: [(String, NSColor)] = [
        ("Red", .systemRed), ("Orange", .systemOrange), ("Green", .systemGreen), ("Blue", .systemBlue),
        ("Black", .black), ("White", .white),
    ]

    private func choose(_ tool: Tool) {
        canvas.tool = tool
        for (t, b) in toolButtons { b.isOn = t == tool }
    }

    private func choose(_ color: NSColor) {
        canvas.pick(color: color)
        for s in swatches { s.isOn = s.color == color }
        UserDefaults.standard.set(Self.colors.first { $0.1 == color }?.0, forKey: "editorColor")
    }

    private func choose(size: CGFloat) {
        canvas.pick(size: size)
        for s in sizeButtons { s.button.isOn = s.size == size }
        UserDefaults.standard.set(Double(size), forKey: "editorSize")
    }

    // MARK: Output. Nothing goes out while private details are still being looked for.

    private func result() -> Shot? {
        guard !checking else {
            HUD.show("Still checking for private details", symbol: "hourglass")
            return nil
        }
        return canvas.export()
    }

    private func hideTapped() { hideSecrets(quiet: false) }

    /// Blocks output at once, before the scan itself starts. `then` runs only if the scan worked.
    private func hideSecrets(quiet: Bool, then: (() -> Void)? = nil) {
        guard !checking else { return }
        checking = true
        outputButtons.forEach { $0.isEnabled = false }
        say("Checking for private details…")
        Task {
            let areas = await TextScan.findSecrets(in: canvas.shot.image)
            canvas.cover(areas ?? [])
            checking = false
            outputButtons.forEach { $0.isEnabled = true }
            guard let areas else {
                say("Couldn't check. Cover private details yourself.")
                return
            }
            say(areas.isEmpty ? (quiet ? "" : "Nothing private found. Check it yourself too.")
                : "Covered \(areas.count). Check the rest yourself.")
            then?()
        }
    }

    private func copyImage() {
        guard let shot = result() else { return }
        Output.deliver(shot, copy: true, save: false)
    }

    private func done() {
        guard let shot = result() else { return }
        // A file that was saved automatically should show what was drawn since.
        Output.deliver(shot, copy: true, save: Settings.autoSave && savedFile != nil, over: savedFile)
        window.close()
    }

    private func pin() {
        guard let shot = result() else { return }
        PinPanel.show(shot)
        window.close()
    }

    private func copyText() {
        guard let shot = result() else { return }
        Task { await AppDelegate.copyText(from: shot) }
    }

    @objc func saveDocument(_ sender: Any?) {
        guard let shot = result() else { return }
        do {
            let url = try Output.save(shot, over: savedFile)
            savedFile = url
            HUD.show("Saved to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
        } catch {
            NSAlert(error: error).beginSheetModal(for: window)
        }
    }

    func windowWillClose(_ notification: Notification) {
        Self.open.remove(self)
        Self.placeAll()
    }
}

/// A panel, because a normal window can't take key presses or cover a full-screen app without activating the app.
private final class EditorWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// One color dot. The ring shows which color is chosen.
private final class Swatch: SoftButton {
    let color: NSColor
    private let dot: Dot

    init(_ name: String, _ color: NSColor, onTap: @escaping () -> Void) {
        self.color = color
        dot = Dot(color)
        super.init(dot, label: name, tip: name, top: 0, side: 0, onTap: onTap)
        radius = 12
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    required init?(coder: NSCoder) { nil }
    var isOn = false { didSet { dot.ring = isOn; setAccessibilityValue(isOn ? "selected" : "") } }

    private final class Dot: NSView {
        let color: NSColor
        var ring = false { didSet { needsDisplay = true } }
        init(_ color: NSColor) { self.color = color; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func draw(_ dirtyRect: NSRect) {
            let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 5.5, dy: 5.5))
            color.setFill()
            dot.fill()
            NSColor.labelColor.withAlphaComponent(0.25).setStroke()
            dot.stroke()
            guard ring else { return }
            let path = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
            path.lineWidth = 2
            NSColor.labelColor.setStroke()
            path.stroke()
        }
    }
}

/// Keeps a small image in the middle of the window.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let doc = documentView?.frame else { return r }
        if r.width > doc.width { r.origin.x = (doc.width - r.width) / 2 }
        if r.height > doc.height { r.origin.y = (doc.height - r.height) / 2 }
        return r
    }
}
