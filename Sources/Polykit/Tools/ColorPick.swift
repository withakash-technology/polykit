import AppKit

/// How a picked color is written.
enum ColorFormat: String, CaseIterable {
    case hex, rgb, hsl

    var title: String { rawValue.uppercased() }

    func text(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "" }
        let v = [c.redComponent, c.greenComponent, c.blueComponent].map { min(max($0, 0), 1) }
        let whole = v.map { Int(($0 * 255).rounded()) }
        switch self {
        case .hex: return String(format: "#%02X%02X%02X", whole[0], whole[1], whole[2])
        case .rgb: return "rgb(\(whole[0]), \(whole[1]), \(whole[2]))"
        case .hsl:
            let high = v.max()!, low = v.min()!, span = high - low, light = (high + low) / 2
            var hue: CGFloat = 0
            if span > 0 {
                hue = high == v[0] ? (v[1] - v[2]) / span : high == v[1] ? (v[2] - v[0]) / span + 2 : (v[0] - v[1]) / span + 4
                if hue < 0 { hue += 6 }
            }
            let strength = span == 0 ? 0 : span / (1 - abs(2 * light - 1))
            return "hsl(\(Int((hue * 60).rounded()) % 360), \(Int((strength * 100).rounded()))%, \(Int((light * 100).rounded()))%)"
        }
    }

    /// The color a `#RRGGBB` text stands for, to show it in clipboard history.
    static func color(in text: String) -> NSColor? {
        guard text.count == 7, text.first == "#", let v = Int(text.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

/// The system magnifier. It needs no Screen Recording permission.
@MainActor
enum ColorPick {
    private static var sampler: NSColorSampler?

    static func start() {
        guard sampler == nil else { return }
        let new = NSColorSampler()
        sampler = new
        new.show { color in
            MainActor.assumeIsolated {
                sampler = nil
                guard let color else { return }   // Esc
                let text = Settings.colorFormat.text(color)
                Output.copy(text: text)
                HUD.show("Copied \(text)", symbol: "circle.fill", tint: color)
            }
        }
    }
}
