#if DEBUG
import AppKit

/// `Polykit --selftest <folder>` checks the logic without any permission, and draws the windows to PNG files.
@MainActor
enum SelfTest {
    private static var failures = 0

    private static func expect(_ ok: Bool, _ name: String) {
        print(ok ? "ok   " : "FAIL ", name)
        if !ok { failures += 1 }
    }

    static func run() -> Never {
        setvbuf(stdout, nil, _IONBF, 0)
        let out = URL(fileURLWithPath: CommandLine.arguments.last!)
        Storage.root = out.appending(path: "data")
        Task { @MainActor in
            await checks(out)
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
        NSApp.run()
        exit(1)
    }

    private static func sample() -> Shot {
        let image = NSImage(size: CGSize(width: 800, height: 420), flipped: true) { r in
            NSColor.white.setFill()
            r.fill()
            let font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black]
            for (i, line) in ["Invoice for March", "Contact: someone@example.com", "Call +1 555 010 9999 today",
                              "Total due is 4250 dollars"].enumerated() {
                (line as NSString).draw(at: CGPoint(x: 40, y: 40 + CGFloat(i) * 60), withAttributes: font)
            }
            return true
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 840, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return Shot(image: rep.cgImage!, scale: 2)
    }

    private static func snapshot(_ view: NSView, _ url: URL, dark: Bool = false) {
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // The window background isn't part of the view, so put one behind it.
        let flat = NSImage(size: view.bounds.size, flipped: false) { r in
            NSColor(white: dark ? 0.15 : 0.95, alpha: 1).setFill()
            r.fill()
            return rep.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        try? NSBitmapImageRep(data: flat.tiffRepresentation!)?.representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func checks(_ out: URL) async {
        // Private details
        for s in ["mail someone@example.com now", "key sk-ant-REDACTED", "AKIAIOSFODNN7EXAMPLE", "+1 555 010 9999",
                  "01700-000000", "4111 1111 1111 1111", "password: hunter2"] {
            expect(!TextScan.secretRanges(in: s).isEmpty, "finds: \(s.prefix(14))…")
        }
        for s in ["Invoice for March", "Total due is 4250 dollars", "2027-01-02 10:30", "version 27.2.1", "1600 × 840", "the password field"] {
            expect(TextScan.secretRanges(in: s).isEmpty, "ignores: \(s)")
        }

        // Recognition and covering on a real picture
        let shot = sample()
        let text = await TextScan.text(in: shot.image)
        expect(text.contains("Invoice for March"), "reads text")
        let areas = await TextScan.secretAreas(in: shot.image)
        expect(areas.count == 2, "covers 2 areas (got \(areas.count))")

        let editor = Editor(shot)
        editor.testCanvas.cover(areas)
        let covered = editor.testCanvas.export()!
        let after = await TextScan.text(in: covered.image)
        expect(!after.contains("example.com") && !after.contains("9999"), "covered text can't be read")
        expect(after.contains("Invoice") && after.contains("4250"), "other text survives")
        expect(covered.image.width == 1600 && covered.image.height == 840, "export keeps full resolution")
        editor.testCanvas.undo(nil)
        expect(editor.testCanvas.drawing.marks.isEmpty, "undo")
        editor.testCanvas.redo(nil)
        expect(editor.testCanvas.drawing.marks.count == 2, "redo")

        // Every tool, and crop
        var d = Drawing(crop: CGRect(x: 20, y: 20, width: 700, height: 380))
        d.marks = editor.testCanvas.drawing.marks + [
            Mark(tool: .arrow, a: CGPoint(x: 560, y: 320), b: CGPoint(x: 300, y: 235), color: .systemRed),
            Mark(tool: .box, a: CGPoint(x: 30, y: 30), b: CGPoint(x: 230, y: 75), color: .systemBlue),
            Mark(tool: .oval, a: CGPoint(x: 540, y: 40), b: CGPoint(x: 690, y: 110), color: .systemRed, size: 1.7),
            Mark(tool: .line, a: CGPoint(x: 40, y: 380), b: CGPoint(x: 240, y: 340), color: .systemBlue, size: 0.65),
            Mark(tool: .highlight, a: CGPoint(x: 40, y: 220), b: CGPoint(x: 280, y: 246), color: .yellow),
            Mark(tool: .text, a: CGPoint(x: 570, y: 310), b: .zero, color: .systemRed, text: "Look here"),
            Mark(tool: .step, a: CGPoint(x: 500, y: 60), b: .zero, color: .systemGreen, number: 1),
            Mark(tool: .blur, a: CGPoint(x: 40, y: 40), b: CGPoint(x: 120, y: 66), color: .black),
            Mark(tool: .pen, a: .zero, b: .zero, points: (0..<40).map { CGPoint(x: 400 + Double($0) * 4, y: 350 + sin(Double($0) / 3) * 14) }, color: .systemOrange),
        ]
        let all = Renderer.export(shot, d)!
        expect(all.image.width == 1400 && all.image.height == 760, "crop size")
        try? Output.png(all)!.write(to: out.appending(path: "export.png"))

        // Drawing with the mouse: draw a box, reshape it by a corner, recolor it, undo each step
        let hand = Editor(shot), canvas = hand.testCanvas
        func drag(_ from: CGPoint, _ to: CGPoint) {
            for (type, p) in [(NSEvent.EventType.leftMouseDown, from), (.leftMouseDragged, to), (.leftMouseUp, to)] {
                let e = NSEvent.mouseEvent(with: type, location: canvas.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                           windowNumber: hand.testWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                switch type {
                case .leftMouseDown: canvas.mouseDown(with: e)
                case .leftMouseDragged: canvas.mouseDragged(with: e)
                default: canvas.mouseUp(with: e)
                }
            }
        }
        func near(_ r: CGRect?, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Bool {
            guard let r else { return false }
            return abs(r.minX - x) < 1 && abs(r.minY - y) < 1 && abs(r.width - w) < 1 && abs(r.height - h) < 1
        }
        canvas.tool = .box
        drag(CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 160))
        expect(near(canvas.drawing.marks.first?.rect, 100, 100, 100, 60), "draws a box")
        canvas.tool = .select
        drag(CGPoint(x: 150, y: 130), CGPoint(x: 150, y: 130))
        drag(CGPoint(x: 200, y: 160), CGPoint(x: 260, y: 220))
        expect(near(canvas.drawing.marks.first?.rect, 100, 100, 160, 120), "a corner reshapes it")
        drag(CGPoint(x: 260, y: 220), CGPoint(x: 60, y: 60))
        expect(near(canvas.drawing.marks.first?.rect, 60, 60, 40, 40), "a corner can cross over")
        drag(CGPoint(x: 80, y: 80), CGPoint(x: 90, y: 90))
        expect(near(canvas.drawing.marks.first?.rect, 70, 70, 40, 40), "the middle moves it")
        canvas.pick(color: .systemBlue)
        canvas.pick(size: 1.7)
        expect(canvas.drawing.marks.first?.color == .systemBlue && canvas.drawing.marks.first?.size == 1.7, "color and size change the selected mark")
        for _ in 0..<4 { canvas.undo(nil) }
        expect(near(canvas.drawing.marks.first?.rect, 100, 100, 160, 120), "each step can be undone")

        // Round trip keeps scale
        let file = out.appending(path: "round.png")
        try? Output.png(shot)!.write(to: file)
        expect(Output.load(file)?.scale == 2, "PNG keeps 2x scale")

        // Clipboard, on a private pasteboard so the real one is untouched
        let board = NSPasteboard(name: .init("polykit.selftest"))
        let store = ClipboardStore.shared
        func put(_ s: String, secret: Bool = false) {
            board.clearContents()
            board.setString(s, forType: .string)
            if secret { board.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
            store.read(board)
        }
        put("one"); put("two"); put("one")
        expect(store.items.map(\.text) == ["one", "two"], "clipboard removes duplicates")
        put("hunter2", secret: true)
        expect(store.items.count == 2, "password manager copies are skipped")
        for i in 0..<230 { put("n\(i)") }
        expect(store.items.count == 200, "clipboard limit")
        board.releaseGlobally()

        // Saving files
        let folder = out.appending(path: "my folder/sub")
        let first = try? Output.save(shot, in: folder), second = try? Output.save(shot, in: folder)
        expect(first != nil && second != nil && first != second, "two files in one second get different names")
        expect(first.flatMap(Output.load)?.image.width == 1600, "saved file opens")
        expect(first != nil && (try? Output.save(shot, over: first, in: folder)) == first, "saving again updates the same file")
        Settings.fileType = "jpg"
        let jpg = try? Output.save(shot, over: first, in: folder)
        expect(jpg?.pathExtension == "jpg" && jpg.flatMap(Output.load)?.scale == 2, "JPG keeps 2x scale")
        UserDefaults.standard.removeObject(forKey: "fileType")
        expect((try? Output.save(shot, in: URL(fileURLWithPath: "/System/no"))) == nil, "a folder that can't be written gives an error")
        expect(Settings.saveFolder.path.hasSuffix("/Pictures/Polykit"), "default save folder")
        Settings.saveFolder = folder
        expect(Settings.saveFolder.path == folder.path, "save folder can be changed")
        UserDefaults.standard.removeObject(forKey: "saveFolder")

        // Color codes
        let red = NSColor(srgbRed: 227 / 255, green: 50 / 255, blue: 32 / 255, alpha: 1)
        expect(ColorFormat.allCases.map { $0.text(red) } == ["#E33220", "rgb(227, 50, 32)", "hsl(6, 78%, 51%)"], "color codes \(ColorFormat.allCases.map { $0.text(red) })")
        expect(ColorFormat.hsl.text(.white) == "hsl(0, 0%, 100%)" && ColorFormat.hex.text(.black) == "#000000", "black and white")
        expect(ColorFormat.color(in: "#E33220").map(ColorFormat.hex.text) == "#E33220" && ColorFormat.color(in: "#notes!") == nil, "reads color codes")

        // Battery parsing
        let json = #"{"SPBluetoothDataType":[{"device_connected":[{"Pods":{"device_minorType":"Headphones","device_batteryLevelLeft":"80%","device_batteryLevelRight":"75%"}},{"M":{"device_minorType":"Mouse","device_batteryLevelMain":"9%"}}]}]}"#
        expect(HeadphoneBattery.parse(Data(json.utf8)) == ["Pods: L 80%  R 75%"], "battery parsing")

        // Reading audio state only; nothing is changed
        let mic = MicController()
        mic.refresh()
        expect(!mic.devices.isEmpty, "finds microphones (\(mic.devices.count))")

        // Shortcut registration
        HotKeys.shared.register()
        expect(HotKeys.shared.failed.isEmpty, "shortcuts are free \(HotKeys.shared.failed.map(\.rawValue))")
        HotKeys.shared.unregister()

        // Screenshot history
        ShotStore.shared.add(shot)
        for _ in 0..<40 where ShotStore.shared.items.first?.text.isEmpty != false { try? await Task.sleep(for: .milliseconds(200)) }
        expect(ShotStore.shared.items.first?.text.contains("Invoice") == true, "screenshot history is searchable")

        // A real editor, opened the way a screenshot opens it. Automatic covering is left alone: isNew is false, so nothing is copied.
        let ready = await AppDelegate.covered(shot)
        let readyText = await ready.asyncText()
        expect(!readyText.contains("example.com") && readyText.contains("Invoice"), "covers without the editor")
        for inFront in [true, false] {
            Settings.editorInFront = inFront
            let live = Editor.show(shot, isNew: false)
            try? await Task.sleep(for: .milliseconds(500))
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let numbers = list.filter { ($0[kCGWindowLayer as String] as? Int ?? 99) <= 3 }.compactMap { $0[kCGWindowNumber as String] as? Int }
            expect(numbers.first == live.testWindow.windowNumber, "editor opens above every other window (in front: \(inFront))")
            expect(live.testWindow.isKeyWindow, "editor takes key presses (in front: \(inFront), app active: \(NSApp.isActive))")
            func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) {
                NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: live.testWindow.windowNumber,
                                                 context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
            }
            press("r", 15, [])
            expect(live.testCanvas.tool == .box, "tool keys work (in front: \(inFront))")
            expect((NSApp.activationPolicy() == .regular) == !inFront, "Dock icon only when not in front")
            let hidden = Editor.hideForCapture()
            expect(hidden.count == 1 && !live.testWindow.isVisible, "editor leaves the screen for a capture")
            Editor.showAgain(hidden)
            expect(live.testWindow.isVisible, "editor comes back")
            live.testWindow.close()
            expect(NSApp.activationPolicy() == .accessory, "no Dock icon after closing")
        }
        UserDefaults.standard.removeObject(forKey: "editorInFront")

        let panel = Panel(mic: mic, awake: KeepAwake()) { _ in }
        // Open and close it for real, under a real menu bar icon.
        let icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        icon.button?.image = Glyph.menuBarImage()
        try? await Task.sleep(for: .milliseconds(400))
        panel.toggle(below: icon.button!)
        expect(panel.isOpen, "panel opens")
        expect(NSScreen.screens.contains { $0.frame.contains(panel.frame) } && panel.frame.height > 250, "panel fits on screen \(panel.frame.size)")
        try? await Task.sleep(for: .milliseconds(300))
        expect(panel.isOpen, "panel stays open")
        panel.toggle(below: icon.button!)
        expect(!panel.isOpen, "second click closes it")
        NSStatusBar.system.removeStatusItem(icon)
        let menu = panel.makeContent()
        panel.showForTest(battery: ["Headphones: L 80%  R 75%"])
        let picker = Picker(title: "t", emptyText: "", pickLabel: "Open", big: true, load: {
            ShotStore.shared.items.map { .init(id: $0.id, title: $0.text.replacingOccurrences(of: "\n", with: " "), detail: "Just now", image: ShotStore.shared.url($0.id), searchText: "", symbol: "photo") }
        }, onPick: { _ in }, onDelete: { _ in })
        let clips = Picker(title: "t", emptyText: "", pickLabel: "Copy", big: false, load: {
            [("https://example.com/a/long/address", "link"), ("Meeting notes for Thursday", "text.alignleft"), ("#E33220", "circle.fill")]
                .map { .init(id: UUID(), title: $0.0, detail: "2 minutes ago", image: nil, searchText: "", symbol: $0.1, tint: ColorFormat.color(in: $0.0)) }
        }, onPick: { _ in }, onDelete: { _ in })
        let nothing = Picker(title: "t", emptyText: "Things you copy will appear here.", pickLabel: "Copy", big: false, load: { [] }, onPick: { _ in }, onDelete: { _ in })
        for (name, view) in [("panel", menu.sized()), ("editor", editor.contentView), ("settings", SettingsWindow.content(.general).sized()), ("settings2", SettingsWindow.content(.screenshots).sized()),
                             ("settings3", SettingsWindow.content(.shortcuts).sized()), ("settings4", SettingsWindow.content(.history).sized()),
                             ("picker", picker.contentView), ("clips", clips.contentView), ("empty", nothing.contentView)] {
            snapshot(view, out.appending(path: name + ".png"))
            snapshot(view, out.appending(path: name + "-dark.png"), dark: true)
        }
    }
}

private extension Shot? {
    func asyncText() async -> String {
        guard let self else { return "" }
        return await TextScan.text(in: self.image)
    }
}

private extension NSView {
    func sized() -> NSView { frame.size = fittingSize; return self }
}
#endif
