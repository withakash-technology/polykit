import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var label: String

    var flags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    var display: String {
        (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + label
    }

    private static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
        79: "F18", 80: "F19", 90: "F20",
    ]

    /// Nil unless the key has a real modifier, or is a function key that is safe to use alone.
    init?(event: NSEvent) {
        let f = event.modifierFlags
        let function = Self.functionKeys[event.keyCode]
        guard function != nil || !f.isDisjoint(with: [.control, .option, .command]) else { return nil }
        var mods = 0
        if f.contains(.control) { mods |= controlKey }
        if f.contains(.option) { mods |= optionKey }
        if f.contains(.shift) { mods |= shiftKey }
        if f.contains(.command) { mods |= cmdKey }
        let typed = event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        let name = function ?? (event.keyCode == 49 ? "Space" : typed)
        guard let scalar = name.unicodeScalars.first, scalar.value > 32, scalar.value != 127, scalar.value < 0xF700 else { return nil }
        self.init(keyCode: UInt32(event.keyCode), carbonModifiers: UInt32(mods), label: name)
    }

    init(keyCode: UInt32, carbonModifiers: UInt32, label: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.label = label
    }
}

enum Action: String, CaseIterable {
    case area, window, screen, ocr, color, mute, clipboard, shots

    var title: String {
        switch self {
        case .area: "Capture Area"
        case .window: "Capture Window"
        case .screen: "Capture Full Screen"
        case .ocr: "Copy Text from Screen"
        case .color: "Pick a Color"
        case .mute: "Mute Microphone"
        case .clipboard: "Clipboard History"
        case .shots: "Screenshot History"
        }
    }

    private var standard: Shortcut {
        let mods = UInt32(controlKey | optionKey)
        return switch self {
        case .screen: Shortcut(keyCode: 18, carbonModifiers: mods, label: "1")
        case .area: Shortcut(keyCode: 19, carbonModifiers: mods, label: "2")
        case .window: Shortcut(keyCode: 20, carbonModifiers: mods, label: "3")
        case .ocr: Shortcut(keyCode: 31, carbonModifiers: mods, label: "O")
        case .color: Shortcut(keyCode: 8, carbonModifiers: mods, label: "C")
        case .mute: Shortcut(keyCode: 46, carbonModifiers: mods, label: "M")
        case .clipboard: Shortcut(keyCode: 9, carbonModifiers: mods, label: "V")
        case .shots: Shortcut(keyCode: 4, carbonModifiers: mods, label: "H")
        }
    }

    var shortcut: Shortcut {
        get {
            guard let data = UserDefaults.standard.data(forKey: "shortcut." + rawValue),
                  let saved = try? JSONDecoder().decode(Shortcut.self, from: data) else { return standard }
            return saved
        }
        nonmutating set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "shortcut." + rawValue)
        }
    }
}

@MainActor
final class HotKeys {
    static let shared = HotKeys()
    var handler: ((Action) -> Void)?
    private(set) var failed = Set<Action>()
    private var refs: [EventHotKeyRef] = []
    private var installed = false

    func register() {
        installHandler()
        unregister()
        failed = []
        for (index, action) in Action.allCases.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4448_4F52, id: UInt32(index))
            let s = action.shortcut
            if RegisterEventHotKey(s.keyCode, s.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                refs.append(ref)
            } else {
                failed.insert(action)
            }
        }
    }

    /// Also used while recording a new shortcut, so the old one doesn't fire.
    func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
    }

    private func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let index = Int(id.id)
            MainActor.assumeIsolated {
                if Action.allCases.indices.contains(index) { HotKeys.shared.handler?(Action.allCases[index]) }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
