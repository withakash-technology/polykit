import AppKit

/// Colors and small controls shared by every window. Each color has a light and a dark value.
enum Theme {
    private static func pair(_ light: Int, _ dark: Int) -> NSColor {
        func rgb(_ v: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark) : rgb(light) }
    }

    /// A see-through version that still follows light and dark mode. `withAlphaComponent` alone would fix it to one.
    static func fade(_ color: NSColor, _ alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            var result = color
            appearance.performAsCurrentDrawingAppearance {
                result = (color.usingColorSpace(.sRGB) ?? color).withAlphaComponent(alpha)
            }
            return result
        }
    }

    /// The brand red, for filled shapes. Small text and icons use `accent`, which is readable on both backgrounds.
    static let brand = pair(0xE33220, 0xE33220)
    static let onBrand = pair(0xFFFFFF, 0xFFFFFF)
    static let accent = pair(0xC22617, 0xFF8273)
    /// Amber means the microphone is in use, or something needs attention. Red on the microphone only ever means muted.
    static let live = pair(0x8A5200, 0xFFC04D)
    static let danger = accent
    static let card = fade(.labelColor, 0.055)
    static let hover = fade(.labelColor, 0.10)
    static let press = fade(.labelColor, 0.17)
    static let line = fade(.labelColor, 0.10)

    static func label(_ text: String, _ size: CGFloat = 13, _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    static func icon(_ symbol: String, _ size: CGFloat = 14, _ color: NSColor = .labelColor) -> NSImageView {
        let v = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        v.symbolConfiguration = .init(pointSize: size, weight: .medium)
        v.contentTintColor = color
        v.setAccessibilityElement(false)
        return v
    }

    static func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let s = NSStackView(views: views)
        s.spacing = spacing
        return s
    }

    static func column(_ views: [NSView], spacing: CGFloat = 8, fill: Bool = false) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        if fill { for v in views { v.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true } }
        return s
    }

    /// Takes up the free space in a row.
    static func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return v
    }
}

extension NSView {
    func pin(_ child: NSView, _ top: CGFloat = 0, _ side: CGFloat = 0, bottom: CGFloat? = nil) {
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: topAnchor, constant: top),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -(bottom ?? top)),
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: side),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -side),
        ])
    }
}

/// Rounded surface that follows light and dark mode.
final class Card: NSView {
    var fill = Theme.card { didSet { needsDisplay = true } }
    var radius: CGFloat = 10
    var outline: NSColor?

    convenience init(_ content: NSView, _ top: CGFloat = 12, _ side: CGFloat = 12, radius: CGFloat = 10) {
        self.init(frame: .zero)
        self.radius = radius
        pin(content, top, side)
    }

    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        if let outline {
            outline.setStroke()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius).stroke()
        }
    }
}

/// A button that holds any content, with hover, pressed, selected and keyboard focus states.
class SoftButton: NSButton {
    var fill: NSColor? { didSet { needsDisplay = true } }
    var radius: CGFloat = 8
    private var hovering = false { didSet { needsDisplay = true } }
    private var onTap: (() -> Void)?

    init(_ content: NSView, label: String, tip: String? = nil, top: CGFloat = 6, side: CGFloat = 8, onTap: @escaping () -> Void) {
        super.init(frame: .zero)
        self.onTap = onTap
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        target = self
        action = #selector(tap)
        toolTip = tip
        setAccessibilityLabel(label)
        pin(content, top, side)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    override var isEnabled: Bool { didSet { alphaValue = isEnabled ? 1 : 0.4 } }
    @objc private func tap() { onTap?() }

    // The labels inside must not swallow the click.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityChildren() -> [Any]? { [] }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func highlight(_ flag: Bool) { super.highlight(flag); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        if let fill { fill.setFill(); path.fill() }
        guard isEnabled else { return }
        if isHighlighted { Theme.press.setFill(); path.fill() } else if hovering { Theme.hover.setFill(); path.fill() }
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill() }
}

/// Square button with one symbol. Can show a selected state.
final class IconButton: SoftButton {
    private let icon: NSImageView
    private let tint: NSColor

    init(_ symbol: String, _ tip: String, size: CGFloat = 30, symbolSize: CGFloat = 14, tint: NSColor = .labelColor, onTap: @escaping () -> Void) {
        icon = Theme.icon(symbol, symbolSize, tint)
        self.tint = tint
        super.init(icon, label: tip, tip: tip, top: 0, side: 0, onTap: onTap)
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    var isOn = false {
        didSet {
            fill = isOn ? Theme.brand : nil
            icon.contentTintColor = isOn ? Theme.onBrand : tint
            setAccessibilityValue(isOn ? "selected" : "")
        }
    }

    func set(symbol: String, tint: NSColor, fill: NSColor?, label: String) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = tint
        self.fill = fill
        toolTip = label
        setAccessibilityLabel(label)
    }
}

/// A key drawn like a keyboard cap, for shortcut hints.
final class KeyCap: NSView {
    init(_ key: String) {
        super.init(frame: .zero)
        let l = Theme.label(key, 11, .medium, .secondaryLabelColor)
        l.setContentCompressionResistancePriority(.required, for: .horizontal)
        let card = Card(l, 1, 5, radius: 4)
        card.outline = Theme.line
        pin(card)
        setContentHuggingPriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { nil }
}
