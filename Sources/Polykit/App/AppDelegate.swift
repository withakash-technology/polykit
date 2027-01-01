import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let mic = MicController()
    private let awake = KeepAwake()
    private let capture = Capture()
    private var statusItem: NSStatusItem!
    private lazy var panel = Panel(mic: mic, awake: awake) { [weak self] in self?.perform($0) }
    private var iconState = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The first copy holds this lock until it ends, so two copies starting together can't both give up.
        let lock = Storage.folder("").appending(path: "lock").path
        var tries = CommandLine.arguments.contains(Restart.flag) ? 50 : 1 // After a restart the old copy may need a moment to end.
        while open(lock, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600) < 0, errno == EWOULDBLOCK {
            tries -= 1
            if tries == 0 { exit(0) }
            usleep(100_000)
        }

        NSApp.mainMenu = makeMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "Polykit"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])

        mic.onChange = { [weak self] in self?.refresh() }
        awake.onChange = { [weak self] in self?.refresh() }
        mic.start()
        HotKeys.shared.handler = { [weak self] in self?.perform($0) }
        HotKeys.shared.register()
        ClipboardStore.shared.start()

        if !UserDefaults.standard.bool(forKey: "didSetUp"), Bundle.main.bundlePath.hasPrefix("/Applications/"),
           (try? LoginItem.set(true)) != nil {
            UserDefaults.standard.set(true, forKey: "didSetUp")
        }
        if !HotKeys.shared.failed.isEmpty {
            HUD.show("Some shortcuts are taken. See Settings.", symbol: "keyboard")
        }
    }

    // MARK: Actions

    private func perform(_ action: Action) {
        switch action {
        case .mute:
            switch mic.toggleMute() {
            case true?: HUD.show("Microphone muted", symbol: "mic.slash.fill")
            case false?: HUD.show("Microphone on", symbol: "mic.fill")
            case nil: HUD.show("This microphone can't be muted", symbol: "exclamationmark.triangle")
            }
        case .clipboard: showClipboard()
        case .shots: showShots()
        case .color: ColorPick.start()
        case .area, .window, .screen, .ocr:
            let wasOpen = panel.isOpen
            panel.close()
            let editors = Editor.hideForCapture()
            Task {
                if wasOpen || !editors.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
                let shot = await capture.run(action)
                Editor.showAgain(editors)
                guard let shot else { return }
                if Settings.playsSound, action != .ocr { Self.shutter?.stop(); Self.shutter?.play() }
                if action == .ocr {
                    await Self.copyText(from: shot)
                } else {
                    ShotStore.shared.add(shot)
                    if Settings.opensEditor { Editor.show(shot, isNew: true) } else { await Self.keep(shot) }
                }
            }
        }
    }

    private static let shutter = NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif", byReference: true)

    /// What happens to a new screenshot when the editor is set not to open.
    private static func keep(_ shot: Shot) async {
        guard Settings.autoCopy || Settings.autoSave else { return HUD.show("Saved to Screenshot History", symbol: "photo") }
        guard let ready = await covered(shot) else {
            return HUD.show("Only in history: couldn't check for private details", symbol: "exclamationmark.triangle")
        }
        Output.deliver(ready, copy: Settings.autoCopy, save: Settings.autoSave)
    }

    /// The screenshot with private details covered, if that is on. Nil if the check failed.
    static func covered(_ shot: Shot) async -> Shot? {
        guard Settings.autoHide else { return shot }
        guard let areas = await TextScan.findSecrets(in: shot.image) else { return nil }
        if areas.isEmpty { return shot }
        return Renderer.export(shot, Drawing(marks: Mark.covers(areas, scale: shot.scale), crop: CGRect(origin: .zero, size: shot.size)))
    }

    static func copyText(from shot: Shot) async {
        async let codes = TextScan.codes(in: shot.image)
        async let text = TextScan.text(in: shot.image)
        let found = (await codes + [await text]).filter { !$0.isEmpty }.joined(separator: "\n")
        guard !found.isEmpty else { return HUD.show("No text found", symbol: "text.viewfinder") }
        Output.copy(text: found)
        HUD.show("Copied: " + found.replacingOccurrences(of: "\n", with: " ").prefix(60), symbol: "text.viewfinder")
    }

    private func showClipboard() {
        if Settings.clipboardOn, [.ask, .alwaysDeny].contains(NSPasteboard.general.accessBehavior) {
            HUD.show("Allow clipboard access in Privacy settings", symbol: "exclamationmark.triangle")
        }
        let store = ClipboardStore.shared
        Picker.show(title: "Clipboard History",
                    emptyText: Settings.clipboardOn ? "Things you copy will appear here." : "Clipboard history is off. Turn it on in Settings.",
                    pickLabel: "Copy", big: false,
                    load: {
                        store.items.map { item in
                            let text = item.text ?? "Image"
                            let line = text.prefix(300).split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                            let color = ColorFormat.color(in: line)
                            return .init(id: item.id, title: line, detail: Self.ago(item.date), image: store.url(item), searchText: text,
                                         symbol: color != nil ? "circle.fill" : text.hasPrefix("http://") || text.hasPrefix("https://") ? "link" : "text.alignleft",
                                         tint: color)
                        }
                    },
                    onPick: {
                        if store.copy($0) { HUD.show("Copied", symbol: "doc.on.doc") }
                        else { HUD.show("This item is missing", symbol: "exclamationmark.triangle") }
                    },
                    onDelete: { store.remove($0) })
    }

    private func showShots() {
        let store = ShotStore.shared
        Picker.show(title: "Screenshot History", emptyText: "Your screenshots will appear here.",
                    pickLabel: "Open", big: true,
                    load: {
                        store.items.map { item in
                            let line = item.text.split(whereSeparator: \.isNewline).joined(separator: " ")
                            return .init(id: item.id, title: line.isEmpty ? "Screenshot" : String(line.prefix(200)),
                                         detail: "\(Self.ago(item.date)), \(item.width) × \(item.height)",
                                         image: store.url(item.id), searchText: item.text, symbol: "photo")
                        }
                    },
                    onPick: { id in
                        guard let shot = Output.load(store.url(id)) else {
                            return HUD.show("This screenshot is missing", symbol: "exclamationmark.triangle")
                        }
                        Editor.show(shot, isNew: false)
                    },
                    onDelete: { store.remove($0) })
    }

    private static func ago(_ date: Date) -> String {
        Date().timeIntervalSince(date) < 60 ? "Just now" : date.formatted(.relative(presentation: .named))
    }

    // MARK: Menu bar icon

    private func updateIcon() {
        let state = mic.isMuted ? "muted" : mic.appsUsingMic.isEmpty ? "idle" : "live"
        let tip = mic.appsUsingMic.isEmpty ? "Polykit" : "Microphone in use: " + mic.appsUsingMic.joined(separator: ", ")
        if statusItem.button?.toolTip != tip { statusItem.button?.toolTip = tip }
        let key = state + (awake.isOn ? "+awake" : "")
        guard key != iconState else { return }
        iconState = key
        let name = state == "muted" ? "mic.slash.fill" : state == "live" ? "mic.fill" : awake.isOn ? "cup.and.saucer.fill" : nil
        var image = name.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) } ?? Glyph.menuBarImage()
        if state == "live" {
            image = image.withSymbolConfiguration(.init(paletteColors: [.systemOrange])) ?? image
            image.isTemplate = false
        } else {
            image.isTemplate = true
        }
        image.accessibilityDescription = "Polykit, microphone \(state)"
        statusItem.button?.image = image
    }

    @objc private func togglePanel() {
        if let button = statusItem.button { panel.toggle(below: button) }
    }

    private func refresh() {
        updateIcon()
        if panel.isOpen { panel.update() }
    }

    /// Never visible, but it is what makes ⌘C, ⌘V, ⌘Z, ⌘S and ⌘W work in this app's windows.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func section(_ title: String, _ entries: [(String, Selector, String)]) {
            let sub = NSMenu(title: title)
            for (name, action, key) in entries { sub.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let i = NSMenuItem()
            i.submenu = sub
            main.addItem(i)
        }
        section("Polykit", [("Hide", #selector(NSApplication.hide(_:)), "h")])
        section("File", [("Save", #selector(Editor.saveDocument(_:)), "s"), ("Close", #selector(NSWindow.performClose(_:)), "w")])
        section("Edit", [("Undo", #selector(Canvas.undo(_:)), "z"), ("Redo", #selector(Canvas.redo(_:)), "Z"),
                         ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                         ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        section("View", [("Zoom In", #selector(Editor.zoomIn(_:)), "="), ("Zoom Out", #selector(Editor.zoomOut(_:)), "-"),
                         ("Fit to Window", #selector(Editor.zoomFit(_:)), "0")])
        return main
    }
}
