import AppKit

/// The window under the menu bar icon.
@MainActor
final class Panel: NSObject, NSWindowDelegate {
    private let mic: MicController
    private let awake: KeepAwake
    private let perform: (Action) -> Void
    private let window: NSPanel
    private(set) var closedAt = Date.distantPast

    private var mute: IconButton!
    private let micName = Theme.label("", 13, .semibold)
    private let micState = Theme.label("", 11)
    private let slider = NSSlider()
    private let volumeRow = NSStackView()
    private let awakeState = Theme.label("", 12, .regular, .secondaryLabelColor)
    private var awakeIcon: NSImageView!
    private let batteryBox = Theme.column([], spacing: 0)
    private var battery: [String] = []
    private static let width: CGFloat = 316

    init(mic: MicController, awake: KeepAwake, perform: @escaping (Action) -> Void) {
        self.mic = mic
        self.awake = awake
        self.perform = perform
        window = PanelWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .popUpMenu
        window.animationBehavior = .none
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.delegate = self
    }

    var isOpen: Bool { window.isVisible }
    var frame: CGRect { window.frame }

    func toggle(below button: NSView) {
        // Clicking the icon first takes focus away, which closes the panel. Don't open it again.
        if isOpen { return close() }
        guard Date().timeIntervalSince(closedAt) > 0.25, let host = button.window else { return }
        mic.refresh()
        let back = NSVisualEffectView()
        back.material = .popover
        back.state = .active
        back.maskImage = Self.mask
        back.pin(makeContent())
        window.contentView = back
        update()
        place(under: host.frame, on: host.screen ?? .underPointer)
        window.makeKeyAndOrderFront(nil)
        Task {
            let new = await HeadphoneBattery.read()
            guard new != battery else { return }
            battery = new
            guard isOpen else { return }
            fillBattery()
            place(under: host.frame, on: host.screen ?? .underPointer)
        }
    }

    func close() {
        guard isOpen else { return }
        closedAt = Date()
        window.orderOut(nil)
        window.contentView = nil
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    private func place(under icon: CGRect, on screen: NSScreen) {
        guard let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = CGSize(width: Self.width, height: content.fittingSize.height)
        let area = screen.visibleFrame
        let x = min(max(icon.midX - size.width / 2, area.minX + 8), area.maxX - size.width - 8)
        window.setFrame(CGRect(x: x, y: icon.minY - size.height - 6, width: size.width, height: size.height), display: true)
        window.invalidateShadow()
    }

    /// Rounded corners for the blurred background.
    private static let mask: NSImage = {
        let r: CGFloat = 14
        let image = NSImage(size: CGSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }()

    // MARK: Content

    func makeContent() -> NSView {
        mute = IconButton("mic.fill", "Mute microphone", size: 40, symbolSize: 17) { [weak self] in self?.perform(.mute) }
        mute.radius = 20

        let names = Theme.column([micName, micState], spacing: 1)
        let chevron = Theme.icon("chevron.up.chevron.down", 10, .secondaryLabelColor)
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        var choose: SoftButton!
        choose = SoftButton(Theme.row([names, Theme.spacer(), chevron]), label: "Choose microphone", tip: "Choose which microphone to lock") { [weak self] in
            guard let self, let choose else { return }
            self.pop(self.micMenu(), from: choose)
        }

        slider.minValue = 0
        slider.maxValue = 1
        slider.controlSize = .small
        slider.trackFillColor = Theme.brand
        slider.target = self
        slider.action = #selector(slide)
        slider.setAccessibilityLabel("Microphone volume")
        volumeRow.setViews([Theme.icon("mic", 9, .secondaryLabelColor), slider, Theme.icon("mic.fill", 13, .secondaryLabelColor)], in: .leading)
        volumeRow.spacing = 8
        let micCard = Card(Theme.column([Theme.row([mute, choose], spacing: 6), volumeRow], spacing: 8, fill: true), 10, 10)

        let tiles = Theme.row([Action.area, .window, .screen, .ocr, .color].map(tile), spacing: 6)
        tiles.distribution = .fillEqually

        awakeIcon = Theme.icon("cup.and.saucer", 14)
        var awakeRow: SoftButton!
        awakeRow = listRow(awakeIcon, "Keep Awake", trailing: awakeState) { [weak self] in
            guard let self, let awakeRow else { return }
            self.pop(self.awakeMenu(), from: awakeRow)
        }
        let list = Theme.column([
            actionRow(.clipboard, "doc.on.clipboard"), actionRow(.shots, "photo.on.rectangle"), awakeRow, batteryBox,
        ], spacing: 0, fill: true)

        let line = Card(frame: .zero)
        line.fill = Theme.line
        line.radius = 0
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        let footer = Theme.row([
            SoftButton(Theme.row([Theme.icon("gearshape", 12, .secondaryLabelColor), Theme.label("Settings", 12)], spacing: 6), label: "Settings", top: 5) { [weak self] in
                self?.close()
                SettingsWindow.show()
            },
            Theme.spacer(),
            SoftButton(Theme.label("Quit Polykit", 12), label: "Quit Polykit", top: 5) { NSApp.terminate(nil) },
        ])

        let all = Theme.column([micCard, tiles, list, line, footer], spacing: 10, fill: true)
        all.setCustomSpacing(6, after: tiles)
        all.setCustomSpacing(6, after: list)
        all.setCustomSpacing(6, after: line)
        let box = NSView()
        box.pin(all, 12, 12, bottom: 8)
        box.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        fillBattery()
        return box
    }

    private func tile(_ action: Action) -> NSView {
        let (symbol, name) = switch action {
        case .area: ("rectangle.dashed", "Area")
        case .window: ("macwindow", "Window")
        case .screen: ("display", "Screen")
        case .color: ("eyedropper", "Color")
        default: ("text.viewfinder", "Text")
        }
        let icon = Theme.icon(symbol, 18, Theme.accent)
        icon.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let stack = Theme.column([icon, Theme.label(name, 12, .medium), Theme.label(action.shortcut.display, 11, .regular, .secondaryLabelColor)], spacing: 2)
        stack.alignment = .centerX
        let b = SoftButton(stack, label: action.title, tip: action.title, top: 9, side: 2) { [weak self] in self?.run(action) }
        b.radius = 10
        b.fill = Theme.card
        return b
    }

    private func listRow(_ icon: NSImageView, _ title: String, trailing: NSView, onTap: @escaping () -> Void) -> SoftButton {
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
        return SoftButton(Theme.row([icon, Theme.label(title), Theme.spacer(), trailing]), label: title, top: 7, onTap: onTap)
    }

    private func actionRow(_ action: Action, _ symbol: String) -> NSView {
        listRow(Theme.icon(symbol, 14), action.title, trailing: Theme.label(action.shortcut.display, 12, .regular, .secondaryLabelColor)) { [weak self] in self?.run(action) }
    }

    private func fillBattery() {
        batteryBox.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for line in battery {
            let parts = line.components(separatedBy: ": ")
            let icon = Theme.icon("headphones", 14)
            icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
            let level = Theme.label(parts.last ?? "", 12, .regular, .secondaryLabelColor)
            level.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = Theme.row([icon, Theme.label(parts.dropLast().joined(separator: ": ")), Theme.spacer(), level])
            row.edgeInsets = NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 8)
            batteryBox.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: batteryBox.widthAnchor).isActive = true
        }
        batteryBox.isHidden = battery.isEmpty
    }

    func showForTest(battery: [String]) { self.battery = battery; fillBattery(); update() }

    /// Copies the current state into the controls that are already on screen.
    func update() {
        guard mute != nil else { return }
        let muted = mic.isMuted, live = !mic.appsUsingMic.isEmpty
        mute.set(symbol: muted ? "mic.slash.fill" : "mic.fill", tint: muted ? Theme.danger : live ? Theme.live : .labelColor,
                 fill: Theme.fade(muted ? Theme.danger : live ? Theme.live : .labelColor, muted || live ? 0.18 : 0.09),
                 label: muted ? "Unmute microphone" : "Mute microphone")
        micName.stringValue = mic.isWaitingForLockedDevice ? mic.lockedName ?? "Microphone" : mic.current?.name ?? "No microphone"
        let (text, color): (String, NSColor) =
            mic.isWaitingForLockedDevice ? ("Not connected. Waiting for it.", .secondaryLabelColor)
            : muted ? ("Muted", Theme.danger)
            : live ? ("In use by " + mic.appsUsingMic.joined(separator: ", "), Theme.live)
            : (mic.lockedUID == nil ? "Not locked" : "Locked", .secondaryLabelColor)
        micState.stringValue = text
        micState.textColor = color
        volumeRow.isHidden = !mic.canChangeVolume
        if NSEvent.pressedMouseButtons == 0 { slider.floatValue = mic.volume }
        awakeState.stringValue = awake.until.map { "Until " + $0.formatted(date: .omitted, time: .shortened) } ?? (awake.isOn ? "On" : "Off")
        awakeState.textColor = awake.isOn ? Theme.accent : .secondaryLabelColor
        awakeIcon.image = NSImage(systemSymbolName: awake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer", accessibilityDescription: nil)
        awakeIcon.contentTintColor = awake.isOn ? Theme.accent : .labelColor
    }

    // MARK: Actions

    private func run(_ action: Action) {
        close()
        // One moment for the panel to leave the screen, so it isn't in the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.perform(action) }
    }

    @objc private func slide() { mic.volume = slider.floatValue }

    private func pop(_ menu: NSMenu, from view: NSView) {
        menu.popUp(positioning: nil, at: NSPoint(x: 8, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
    }

    private func item(_ title: String, _ selector: Selector, on: Bool = false, in menu: NSMenu) -> NSMenuItem {
        let i = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
        i.target = self
        i.state = on ? .on : .off
        return i
    }

    private func micMenu() -> NSMenu {
        let menu = NSMenu()
        for device in mic.devices {
            item("Lock to \(device.name)", #selector(lockMic(_:)), on: device.uid == mic.lockedUID, in: menu).representedObject = device.uid
        }
        menu.addItem(.separator())
        _ = item("Don't Lock", #selector(unlockMic), on: mic.lockedUID == nil, in: menu)
        return menu
    }

    private func awakeMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, minutes) in [("30 Minutes", 30), ("1 Hour", 60), ("3 Hours", 180), ("Until I Turn It Off", 0)] {
            item(title, #selector(startAwake(_:)), in: menu).tag = minutes
        }
        if awake.isOn {
            menu.addItem(.separator())
            _ = item("Turn Off", #selector(stopAwake), in: menu)
        }
        return menu
    }

    @objc private func lockMic(_ sender: NSMenuItem) {
        if let device = mic.devices.first(where: { $0.uid == sender.representedObject as? String }) { mic.lock(device) }
    }
    @objc private func unlockMic() { mic.lockedUID = nil }
    @objc private func startAwake(_ sender: NSMenuItem) { awake.start(minutes: sender.tag == 0 ? nil : sender.tag) }
    @objc private func stopAwake() { awake.stop() }

    private final class PanelWindow: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { (delegate as? Panel)?.close() }
    }
}
