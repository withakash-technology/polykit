import AppKit

enum Settings {
    private static let store = UserDefaults.standard
    private static func flag(_ key: String, _ standard: Bool = true) -> Bool { store.object(forKey: key) as? Bool ?? standard }

    static var opensEditor: Bool { get { flag("opensEditor") } set { store.set(newValue, forKey: "opensEditor") } }
    static var editorInFront: Bool { get { flag("editorInFront") } set { store.set(newValue, forKey: "editorInFront") } }
    static var autoCopy: Bool { get { flag("autoCopy") } set { store.set(newValue, forKey: "autoCopy") } }
    static var autoHide: Bool { get { flag("autoHide") } set { store.set(newValue, forKey: "autoHide") } }
    static var autoSave: Bool { get { flag("autoSave", false) } set { store.set(newValue, forKey: "autoSave") } }
    static var showsPointer: Bool { get { flag("showsPointer", false) } set { store.set(newValue, forKey: "showsPointer") } }
    static var playsSound: Bool { get { flag("playsSound", false) } set { store.set(newValue, forKey: "playsSound") } }
    static var clipboardOn: Bool { get { flag("clipboardOn") } set { store.set(newValue, forKey: "clipboardOn") } }

    static var saveFolder: URL {
        get {
            store.string(forKey: "saveFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Pictures/Polykit")
        }
        set { store.set(newValue.path, forKey: "saveFolder") }
    }
    /// "png" or "jpg".
    static var fileType: String { get { store.string(forKey: "fileType") == "jpg" ? "jpg" : "png" } set { store.set(newValue, forKey: "fileType") } }
    static var colorFormat: ColorFormat {
        get { store.string(forKey: "colorFormat").flatMap(ColorFormat.init) ?? .hex }
        set { store.set(newValue.rawValue, forKey: "colorFormat") }
    }
    static var keepShots: Int { get { max(0, store.integer(forKey: "keepShots")).or(300) } set { store.set(newValue, forKey: "keepShots") } }
    static var keepClips: Int { get { max(0, store.integer(forKey: "keepClips")).or(200) } set { store.set(newValue, forKey: "keepClips") } }
}

private extension Int {
    func or(_ other: Int) -> Int { self == 0 ? other : self }
}

@MainActor
final class SettingsWindow: NSObject {
    enum Tab: String, CaseIterable { case general, screenshots, shortcuts, history }

    private static let shared = SettingsWindow()
    private static let width: CGFloat = 440
    private var window: NSWindow?
    private var tab = Tab.general

    static func show() {
        NSApp.activate()
        shared.build()
        shared.window?.orderFrontRegardless()
        shared.window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        window?.close()
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.level = .floating // The editor floats too, and must not cover this.
        w.title = "Polykit Settings"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        window = w
        reload()
        w.center()
    }

    /// Draws the current tab again. The top edge stays where it is.
    private func reload() {
        guard let window else { return }
        let top = window.frame.maxY
        let content = Self.content(tab)
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.setFrameOrigin(CGPoint(x: window.frame.minX, y: top - window.frame.height))
    }

    // MARK: Content

    static func content(_ tab: Tab) -> NSView {
        let icon = NSImageView(image: NSImage(size: CGSize(width: 64, height: 64), flipped: false) {
            Glyph.drawAppIcon(in: $0, dark: NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            return true
        })
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let header = Theme.row([icon, Theme.column([Theme.label("Polykit", 20, .bold), Theme.label("Version \(version)", 11, .regular, .secondaryLabelColor)], spacing: 1)], spacing: 8)
        let tabs = NSSegmentedControl(labels: Tab.allCases.map { $0.rawValue.capitalized }, trackingMode: .selectOne, target: shared, action: #selector(changeTab(_:)))
        tabs.selectedSegment = Tab.allCases.firstIndex(of: tab)!
        tabs.segmentDistribution = .fillEqually
        tabs.setAccessibilityLabel("Settings section")

        let all = Theme.column([header, tabs] + parts(tab), spacing: 16, fill: true)
        all.setCustomSpacing(10, after: header)
        let box = NSView()
        box.pin(all, 32, 20, bottom: 20)
        box.widthAnchor.constraint(equalToConstant: width).isActive = true
        return box
    }

    private static func parts(_ tab: Tab) -> [NSView] {
        switch tab {
        case .general:
            return [part(nil, [
                toggle("Open at login", "Also reopens after a crash", LoginItem.isEnabled) { s in
                    do { try LoginItem.set(s.state == .on) } catch { NSAlert(error: error).runModal() }
                    s.state = LoginItem.isEnabled ? .on : .off
                },
                row("Color code", "What the color picker copies", Choice(ColorFormat.allCases.map { ($0.title, $0) }, Settings.colorFormat, "Color code") { Settings.colorFormat = $0; return true }),
            ])]
        case .screenshots:
            return [
                part("After you take one", [
                    toggle("Open the editor", "Right after you take a screenshot", Settings.opensEditor) { Settings.opensEditor = $0.state == .on },
                    toggle("Keep the editor in front", "Stays above other apps until you close it", Settings.editorInFront) { Settings.editorInFront = $0.state == .on; Editor.placeAll() },
                    toggle("Copy it", "Ready to paste right away", Settings.autoCopy) { Settings.autoCopy = $0.state == .on },
                    toggle("Save it as a file", "Without pressing ⌘S", Settings.autoSave) { Settings.autoSave = $0.state == .on },
                    toggle("Cover private details", "Emails, phone numbers, cards and keys", Settings.autoHide) { Settings.autoHide = $0.state == .on },
                ]),
                part("Files", [
                    row("Save folder", (Settings.saveFolder.path as NSString).abbreviatingWithTildeInPath, Theme.row([
                        button("Show") { shared.showFolder() }, button("Change…") { shared.changeFolder() },
                    ], spacing: 6)),
                    row("File type", "JPG is smaller, PNG is sharper", Choice([("PNG", "png"), ("JPG", "jpg")], Settings.fileType, "File type") { Settings.fileType = $0; return true }),
                ]),
                part("While taking one", [
                    toggle("Show the mouse pointer", nil, Settings.showsPointer) { Settings.showsPointer = $0.state == .on },
                    toggle("Play a sound", nil, Settings.playsSound) { Settings.playsSound = $0.state == .on },
                ]),
            ]
        case .shortcuts:
            return [part(nil, Action.allCases.map { row($0.title, nil, ShortcutButton($0)) }), note("Click a shortcut, then press the new keys.")]
        case .history:
            return [
                part("Clipboard", [
                    toggle("Keep clipboard history", "Skips what password managers mark as private", Settings.clipboardOn) { Settings.clipboardOn = $0.state == .on; ClipboardStore.shared.start() },
                    row("Keep the last", nil, Choice([50, 200, 500].map { ("\($0) items", $0) }, Settings.keepClips, "Clipboard items to keep") { new in
                        guard shared.allows(new, of: ClipboardStore.shared.items.count) else { return false }
                        Settings.keepClips = new
                        ClipboardStore.shared.applyLimit()
                        return true
                    }),
                    row("Clear clipboard history", nil, button("Clear…") { if shared.confirm("Clear clipboard history?", "Clear") { ClipboardStore.shared.clear() } }),
                ]),
                part("Screenshots", [
                    row("Keep the last", nil, Choice([100, 300, 1000].map { ("\($0) screenshots", $0) }, Settings.keepShots, "Screenshots to keep") { new in
                        guard shared.allows(new, of: ShotStore.shared.items.count) else { return false }
                        Settings.keepShots = new
                        ShotStore.shared.applyLimit()
                        return true
                    }),
                    row("Clear screenshot history", nil, button("Clear…") { if shared.confirm("Clear screenshot history?", "Clear") { ShotStore.shared.clear() } }),
                ]),
                note("Both histories stay on this Mac, unencrypted. Screenshot history keeps the original picture, without covered areas. Saved files are separate and stay when you clear it."),
            ]
        }
    }

    private static func part(_ title: String?, _ views: [NSView]) -> NSView {
        var all: [NSView] = []
        for v in views {
            if !all.isEmpty {
                let line = Card(frame: .zero)
                line.fill = Theme.line
                line.radius = 0
                line.heightAnchor.constraint(equalToConstant: 1).isActive = true
                all.append(line)
            }
            all.append(v)
        }
        let card = Card(Theme.column(all, spacing: 0, fill: true), 2, 12)
        guard let title else { return card }
        return Theme.column([Theme.label(title, 13, .semibold), card], spacing: 8, fill: true)
    }

    private static func row(_ title: String, _ detail: String? = nil, _ control: NSView) -> NSView {
        var texts = [Theme.label(title)]
        if let detail {
            let small = Theme.label(detail, 11, .regular, .secondaryLabelColor)
            small.lineBreakMode = .byTruncatingMiddle
            small.toolTip = detail
            texts.append(small)
        }
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        let r = Theme.row([Theme.column(texts, spacing: 1), Theme.spacer(), control], spacing: 12)
        r.heightAnchor.constraint(equalToConstant: detail == nil ? 36 : 46).isActive = true
        return r
    }

    private static func toggle(_ title: String, _ detail: String?, _ on: Bool, _ onChange: @escaping (NSSwitch) -> Void) -> NSView {
        let s = Toggle(onChange)
        s.state = on ? .on : .off
        s.setAccessibilityLabel(title)
        return row(title, detail, s)
    }

    private static func button(_ title: String, _ onTap: @escaping () -> Void) -> NSButton { TapButton(title, onTap) }

    private static func note(_ text: String) -> NSView {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = .systemFont(ofSize: 11)
        l.textColor = .secondaryLabelColor
        l.preferredMaxLayoutWidth = width - 40
        return l
    }

    // MARK: Actions

    @objc private func changeTab(_ sender: NSSegmentedControl) {
        tab = Tab.allCases[sender.selectedSegment]
        reload()
    }

    private func showFolder() {
        let folder = Settings.saveFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !NSWorkspace.shared.open(folder) { HUD.show("Can't open this folder", symbol: "exclamationmark.triangle") }
    }

    private func changeFolder() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = Settings.saveFolder
        panel.prompt = "Save Here"
        panel.message = "Choose where screenshots are saved"
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .OK, let url = panel.url else { return }
            guard FileManager.default.isWritableFile(atPath: url.path) else {
                return HUD.show("Polykit can't save in this folder", symbol: "exclamationmark.triangle")
            }
            Settings.saveFolder = url
            self?.reload()
        }
    }

    /// Asks before a lower limit deletes anything.
    private func allows(_ limit: Int, of count: Int) -> Bool {
        count <= limit || confirm("Delete the oldest \(count - limit)?", "Delete")
    }

    private func confirm(_ title: String, _ yes: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = "This can't be undone."
        a.addButton(withTitle: yes).hasDestructiveAction = true
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }
}

private final class Toggle: NSSwitch {
    private var onChange: ((NSSwitch) -> Void)?
    convenience init(_ onChange: @escaping (NSSwitch) -> Void) {
        self.init(frame: .zero)
        self.onChange = onChange
        controlSize = .small
        target = self
        action = #selector(changed)
    }
    @objc private func changed() { onChange?(self) }
}

private final class TapButton: NSButton {
    private var onTap: (() -> Void)?
    convenience init(_ title: String, _ onTap: @escaping () -> Void) {
        self.init(frame: .zero)
        self.title = title
        self.onTap = onTap
        bezelStyle = .rounded
        target = self
        action = #selector(tapped)
    }
    @objc private func tapped() { onTap?() }
}

/// A pop-up menu of fixed choices. `onChange` returns false to keep the old one.
private final class Choice<Value: Equatable>: NSPopUpButton {
    private var values: [Value] = []
    private var last = 0
    private var onChange: ((Value) -> Bool)?

    convenience init(_ choices: [(String, Value)], _ current: Value, _ label: String, _ onChange: @escaping (Value) -> Bool) {
        self.init(frame: .zero, pullsDown: false)
        values = choices.map(\.1)
        self.onChange = onChange
        addItems(withTitles: choices.map(\.0))
        last = values.firstIndex(of: current) ?? 0
        selectItem(at: last)
        target = self
        action = #selector(changed)
        setAccessibilityLabel(label)
    }

    @objc private func changed() {
        if onChange?(values[indexOfSelectedItem]) == true { last = indexOfSelectedItem } else { selectItem(at: last) }
    }
}

/// Click, then press the new shortcut. Esc cancels.
private final class ShortcutButton: NSButton {
    private let item: Action
    private var monitor: Any?

    init(_ item: Action) {
        self.item = item
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(record)
        widthAnchor.constraint(equalToConstant: 110).isActive = true
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func refresh() {
        let bad = HotKeys.shared.failed.contains(item)
        title = item.shortcut.display + (bad ? " ⚠︎" : "")
        toolTip = bad ? "Another app is using this shortcut. Click to choose another." : "Click, then press a new shortcut"
    }

    @objc private func record() {
        guard monitor == nil else { return finish() }
        HotKeys.shared.unregister()
        title = "Press keys…"
        // Closing or leaving the window ends it too. Otherwise every shortcut would stay off.
        NotificationCenter.default.addObserver(self, selector: #selector(finish), name: NSWindow.didResignKeyNotification, object: window)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDown {
                self.finish()
                let onSelf = event.window === self.window && self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                return onSelf ? nil : event
            }
            if event.keyCode == 53 { self.finish(); return nil }
            guard let new = Shortcut(event: event),
                  !Action.allCases.contains(where: { $0 != self.item && $0.shortcut.display == new.display }) else {
                NSSound.beep()
                return nil
            }
            self.item.shortcut = new
            self.finish()
            return nil
        }
    }

    @objc private func finish() {
        NotificationCenter.default.removeObserver(self)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        HotKeys.shared.register()
        refresh()
    }
}
