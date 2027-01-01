import AppKit
import IOKit.pwr_mgt

@MainActor
final class KeepAwake {
    private var assertion: IOPMAssertionID = 0
    private var timer: DispatchSourceTimer?
    private(set) var isOn = false
    private(set) var until: Date?
    var onChange: (() -> Void)?

    func start(minutes: Int?) {
        stop()
        isOn = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "Polykit: Keep Awake" as CFString, &assertion) == noErr
        if isOn, let minutes {
            until = Date().addingTimeInterval(Double(minutes) * 60)
            // Wall clock time: a Timer stands still while the Mac sleeps and would end too late.
            let t = DispatchSource.makeTimerSource(queue: .main)
            t.schedule(wallDeadline: .now() + Double(minutes) * 60, leeway: .seconds(1))
            t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.stop() } }
            t.resume()
            timer = t
        }
        onChange?()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        until = nil
        if isOn { IOPMAssertionRelease(assertion) }
        isOn = false
        onChange?()
    }
}

/// Reads headphone battery levels from system_profiler. Runs only when the menu opens.
enum HeadphoneBattery {
    static func read() async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return parse(data)
        }.value
    }

    static func parse(_ data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        return sections.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }.flatMap { entry in
            entry.compactMap { name, value -> String? in
                guard let info = value as? [String: Any],
                      ["Headphones", "Headset"].contains(info["device_minorType"] as? String ?? "") else { return nil }
                let parts = [("Left", "L"), ("Right", "R"), ("Case", "Case"), ("Main", "")].compactMap { key, label in
                    (info["device_batteryLevel" + key] as? String).map { label.isEmpty ? $0 : "\(label) \($0)" }
                }
                return parts.isEmpty ? nil : "\(name): " + parts.joined(separator: "  ")
            }
        }
    }
}

@MainActor
enum Restart {
    static let flag = "--restarted"

    static func now() {
        // Started by the login agent: it starts the app again after any exit that isn't clean.
        if ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == LoginItem.label, LoginItem.isEnabled { exit(1) }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = [flag]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { app, _ in
            DispatchQueue.main.async {
                if app == nil { HUD.show("Couldn't restart. Quit Polykit and open it again.", symbol: "exclamationmark.triangle") } else { exit(0) }
            }
        }
    }
}

/// A LaunchAgent opens the app at login and also brings it back after a crash. A normal Quit stays quit.
enum LoginItem {
    static let label = "com.akash.polykit"
    private static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func set(_ on: Bool) throws {
        guard on else {
            if isEnabled { try FileManager.default.removeItem(at: url) }
            return
        }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [Bundle.main.executablePath ?? ""],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
            "AssociatedBundleIdentifiers": [label],
        ]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url, options: .atomic)
    }
}

/// Small message at the top right of the screen with the pointer. Never takes focus.
@MainActor
enum HUD {
    private static var panel: NSPanel?
    private static var generation = 0

    static func show(_ text: String, symbol: String, tint: NSColor? = nil) {
        panel?.orderOut(nil)
        generation += 1
        let mine = generation

        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        icon.contentTintColor = tint ?? (symbol.hasPrefix("mic.slash") ? Theme.danger : symbol.hasPrefix("exclam") ? Theme.live : .labelColor)
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 340).isActive = true
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)

        let back = NSVisualEffectView()
        back.material = .popover
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 12
        back.layer?.masksToBounds = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        back.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: back.topAnchor), stack.bottomAnchor.constraint(equalTo: back.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: back.leadingAnchor), stack.trailingAnchor.constraint(equalTo: back.trailingAnchor),
        ])

        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.backgroundColor = .clear
        p.isOpaque = false
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = back
        p.setContentSize(stack.fittingSize)
        let area = NSScreen.underPointer.visibleFrame
        p.setFrameOrigin(NSPoint(x: area.maxX - p.frame.width - 16, y: area.maxY - p.frame.height - 12))
        p.orderFrontRegardless()
        panel = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            guard mine == generation else { return }
            panel?.orderOut(nil)
            panel = nil
        }
    }
}

extension NSScreen {
    @MainActor static var underPointer: NSScreen {
        screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main ?? screens[0]
    }

    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
    }
}
