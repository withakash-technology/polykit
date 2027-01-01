import AppKit

enum Tool: String, CaseIterable {
    case select, arrow, line, box, oval, pen, highlight, text, step, blur, hide, crop

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .box: "rectangle"
        case .oval: "circle"
        case .pen: "scribble"
        case .highlight: "highlighter"
        case .text: "textformat"
        case .step: "1.circle"
        case .blur: "square.grid.3x3.fill"
        case .hide: "rectangle.fill"
        case .crop: "crop"
        }
    }

    var title: String {
        switch self {
        case .select: "Move"
        case .hide: "Cover"
        case .step: "Step number"
        default: rawValue.capitalized
        }
    }

    var key: String {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .line: "l"
        case .box: "r"
        case .oval: "o"
        case .pen: "p"
        case .highlight: "h"
        case .text: "t"
        case .step: "n"
        case .blur: "b"
        case .hide: "x"
        case .crop: "c"
        }
    }

    /// Whether the color and size controls change it.
    var hasStyle: Bool { ![.select, .highlight, .blur, .hide, .crop].contains(self) }
}

struct Mark {
    var tool: Tool
    var a: CGPoint
    var b: CGPoint
    var points: [CGPoint] = []
    var color: NSColor
    var text = ""
    var number = 0
    /// Scales line widths, text and step numbers.
    var size: CGFloat = 1

    static func font(_ size: CGFloat) -> NSFont { .systemFont(ofSize: 20 * size, weight: .semibold) }

    /// Black covers for areas given in image pixels.
    static func covers(_ areas: [CGRect], scale k: CGFloat) -> [Mark] {
        areas.map { Mark(tool: .hide, a: CGPoint(x: $0.minX / k, y: $0.minY / k), b: CGPoint(x: $0.maxX / k, y: $0.maxY / k), color: .black) }
    }

    /// The points that can be dragged to reshape it: both ends of a line, or the corners of a shape.
    var handles: [CGPoint] {
        switch tool {
        case .arrow, .line: [a, b]
        case .box, .oval, .highlight, .blur, .hide:
            [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
             CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        default: []
        }
    }

    /// Moves one handle. The other end, or the opposite corner, stays where it is.
    mutating func drag(handle i: Int, to p: CGPoint) {
        let all = handles
        guard all.indices.contains(i) else { return }
        if all.count == 2 { if i == 0 { a = p } else { b = p } } else { a = all[(i + 2) % 4]; b = p }
    }

    var rect: CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }

    var bounds: CGRect {
        switch tool {
        case .pen: points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -4 * size, dy: -4 * size)
        case .text: CGRect(origin: a, size: (text as NSString).size(withAttributes: [.font: Self.font(size)]))
        case .step: CGRect(x: a.x, y: a.y, width: 0, height: 0).insetBy(dx: -14 * size, dy: -14 * size)
        default: rect
        }
    }

    mutating func move(_ dx: CGFloat, _ dy: CGFloat) {
        func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        a = m(a); b = m(b); points = points.map(m)
    }
}

/// What undo restores.
struct Drawing {
    var marks: [Mark] = []
    var crop: CGRect
}

enum Renderer {
    /// Draws into a flipped context whose origin is the top left of the full image, in points.
    static func draw(_ shot: Shot, _ marks: [Mark]) {
        NSImage(cgImage: shot.image, size: shot.size).draw(
            in: CGRect(origin: .zero, size: shot.size), from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        marks.forEach { draw($0, shot) }
    }

    static func export(_ shot: Shot, _ drawing: Drawing) -> Shot? {
        let k = shot.scale
        let w = Int((drawing.crop.width * k).rounded()), h = Int((drawing.crop.height * k).rounded())
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        func context(_ space: CGColorSpace?) -> CGContext? {
            space.flatMap { CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: $0, bitmapInfo: info) }
        }
        guard w > 0, h > 0, let ctx = context(shot.image.colorSpace) ?? context(CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: k, y: -k)
        ctx.translateBy(x: -drawing.crop.minX, y: -drawing.crop.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(shot, drawing.marks)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage().map { Shot(image: $0, scale: k) }
    }

    private static func draw(_ m: Mark, _ shot: Shot) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        m.color.set()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch m.tool {
        case .arrow:
            let length = hypot(m.b.x - m.a.x, m.b.y - m.a.y)
            guard length > 1 else { return }
            let angle = atan2(m.b.y - m.a.y, m.b.x - m.a.x)
            let head = min(18 * m.size, max(8, length * 0.4))
            ctx.setLineWidth(4 * m.size)
            ctx.move(to: m.a)
            ctx.addLine(to: CGPoint(x: m.b.x - cos(angle) * head * 0.8, y: m.b.y - sin(angle) * head * 0.8))
            ctx.strokePath()
            ctx.move(to: m.b)
            for side in [-0.48, 0.48] {
                ctx.addLine(to: CGPoint(x: m.b.x - cos(angle + side) * head, y: m.b.y - sin(angle + side) * head))
            }
            ctx.closePath()
            ctx.fillPath()
        case .line:
            ctx.setLineWidth(4 * m.size)
            ctx.move(to: m.a)
            ctx.addLine(to: m.b)
            ctx.strokePath()
        case .box, .oval:
            let path = m.tool == .box ? NSBezierPath(roundedRect: m.rect, xRadius: 3, yRadius: 3) : NSBezierPath(ovalIn: m.rect)
            path.lineWidth = 3 * m.size
            path.stroke()
        case .pen:
            guard let first = m.points.first else { return }
            ctx.setLineWidth(4 * m.size)
            ctx.move(to: first)
            m.points.dropFirst().forEach { ctx.addLine(to: $0) }
            ctx.strokePath()
        case .highlight:
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(NSColor(srgbRed: 1, green: 0.9, blue: 0.2, alpha: 1).cgColor)
            ctx.fill(m.rect)
        case .text:
            (m.text as NSString).draw(at: m.a, withAttributes: [.font: Mark.font(m.size), .foregroundColor: m.color])
        case .step:
            ctx.fillEllipse(in: m.bounds)
            let label = "\(m.number)" as NSString
            let light = (m.color.usingColorSpace(.sRGB)?.brightnessComponent ?? 0) > 0.9 && (m.color.usingColorSpace(.sRGB)?.saturationComponent ?? 1) < 0.5
            let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15 * m.size, weight: .bold), .foregroundColor: light ? NSColor.black : .white]
            let size = label.size(withAttributes: style)
            label.draw(at: CGPoint(x: m.a.x - size.width / 2, y: m.a.y - size.height / 2), withAttributes: style)
        case .blur:
            pixelate(m.rect, shot, ctx)
        case .hide:
            ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
            ctx.fill(m.rect)
        case .select, .crop:
            break
        }
    }

    private static func pixelate(_ rect: CGRect, _ shot: Shot, _ ctx: CGContext) {
        let area = rect.intersection(CGRect(origin: .zero, size: shot.size))
        let k = shot.scale
        let pixels = CGRect(x: area.minX * k, y: area.minY * k, width: area.width * k, height: area.height * k).integral
        guard area.width > 1, area.height > 1, let part = shot.image.cropping(to: pixels) else { return }
        let w = max(1, Int(area.width / 12)), h = max(1, Int(area.height / 12))
        guard let small = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        small.interpolationQuality = .high
        small.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let blocks = small.makeImage() else { return }
        ctx.interpolationQuality = .none
        ctx.translateBy(x: 0, y: area.minY + area.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(blocks, in: area)
    }
}

@MainActor
final class Canvas: NSView, NSTextFieldDelegate, NSMenuItemValidation {
    let shot: Shot
    private(set) var drawing: Drawing
    private var undoStack: [Drawing] = []
    private var redoStack: [Drawing] = []
    private var draft: Mark?
    private var selected: Int?
    private var dragFrom: CGPoint?
    private var beforeDrag: Drawing?
    private var grip: Int?
    private var field: NSTextField?
    /// Undo depth right after an existing text was lifted out for editing.
    private var liftedAt: Int?

    private(set) var color = NSColor.systemRed
    private(set) var size: CGFloat = 1
    var tool = Tool.arrow { didSet { commitText(); recordMove(); selected = nil; needsDisplay = true; window?.invalidateCursorRects(for: self) } }
    var onKey: ((String) -> Bool)?
    var onCopy: (() -> Void)?
    var onDone: (() -> Void)?
    var onChange: (() -> Void)?
    var onResize: (() -> Void)?

    init(_ shot: Shot) {
        self.shot = shot
        drawing = Drawing(crop: CGRect(origin: .zero, size: shot.size))
        super.init(frame: CGRect(origin: .zero, size: shot.size))
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(visibleRect, cursor: tool == .select ? .arrow : tool == .text ? .iBeam : .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.translateBy(x: -drawing.crop.minX, y: -drawing.crop.minY)
        Renderer.draw(shot, drawing.marks + (draft.map { [$0] } ?? []))
        if let draft, draft.tool == .crop {
            ctx.addRect(drawing.crop)
            ctx.addRect(draft.rect)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.fillPath(using: .evenOdd)
        }
        if let selected, drawing.marks.indices.contains(selected) {
            let path = NSBezierPath(rect: drawing.marks[selected].bounds.insetBy(dx: -5, dy: -5))
            path.setLineDash([4, 3], count: 2, phase: 0)
            NSColor.controlAccentColor.setStroke()
            path.stroke()
            for p in drawing.marks[selected].handles {
                let dot = NSBezierPath(ovalIn: CGRect(origin: p, size: .zero).insetBy(dx: -4.5 / zoom, dy: -4.5 / zoom))
                dot.lineWidth = 1.5 / zoom
                NSColor.white.setFill()
                dot.fill()
                dot.stroke()
            }
        }
        ctx.restoreGState()
        // A thin edge, so a picture with the same color as the window still has a visible end. Not exported.
        NSColor.gray.withAlphaComponent(0.35).setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }

    private var zoom: CGFloat { max(0.1, enclosingScrollView?.magnification ?? 1) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Sets the color for what comes next, and for the selected mark.
    func pick(color new: NSColor) {
        color = new
        field?.textColor = new
        restyle { $0.color = new }
    }

    func pick(size new: CGFloat) {
        size = new
        if let field {
            field.font = Mark.font(new)
            field.frame.size.height = 28 * new
        }
        restyle { $0.size = new }
    }

    private func restyle(_ body: (inout Mark) -> Void) {
        guard let s = selected, drawing.marks.indices.contains(s), drawing.marks[s].tool.hasStyle else { return }
        recordMove()
        change { body(&$0.marks[s]) }
    }

    func export() -> Shot? {
        commitText()
        return Renderer.export(shot, drawing)
    }

    // MARK: Changes and undo

    private func change(_ body: (inout Drawing) -> Void) {
        undoStack.append(drawing)
        redoStack = []
        body(&drawing)
        refresh()
    }

    private func refresh() {
        if let s = selected, !drawing.marks.indices.contains(s) { selected = nil }
        if frame.size != drawing.crop.size {
            setFrameSize(drawing.crop.size)
            onResize?()
        }
        needsDisplay = true
        onChange?()
    }

    /// Covers areas given in image pixels.
    func cover(_ areas: [CGRect]) {
        guard !areas.isEmpty else { return }
        recordMove() // A drag may be under way. Undoing it must not take the covers away.
        change { $0.marks += Mark.covers(areas, scale: shot.scale) }
        if dragFrom != nil { beforeDrag = drawing }
    }

    private func recordMove() {
        if let s = selected, let before = beforeDrag, before.marks.indices.contains(s), drawing.marks.indices.contains(s),
           before.marks[s].bounds != drawing.marks[s].bounds || before.marks[s].handles != drawing.marks[s].handles {
            undoStack.append(before)
            redoStack = []
            onChange?()
        }
        beforeDrag = nil
    }

    @objc func undo(_ sender: Any?) {
        commitText()
        recordMove()
        selected = nil
        guard let last = undoStack.popLast() else { return }
        redoStack.append(drawing)
        drawing = last
        refresh()
    }

    @objc func redo(_ sender: Any?) {
        commitText()
        recordMove()
        selected = nil
        guard let next = redoStack.popLast() else { return }
        undoStack.append(drawing)
        drawing = next
        refresh()
    }

    @objc func copy(_ sender: Any?) { onCopy?() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): !undoStack.isEmpty || field != nil
        case #selector(redo(_:)): !redoStack.isEmpty
        default: true
        }
    }

    // MARK: Mouse

    private func point(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: p.x + drawing.crop.minX, y: p.y + drawing.crop.minY)
    }

    private func hit(_ p: CGPoint) -> Int? { drawing.marks.lastIndex { $0.bounds.insetBy(dx: -6, dy: -6).contains(p) } }

    override func mouseDown(with event: NSEvent) {
        let hadText = field != nil
        commitText()
        window?.makeFirstResponder(self)
        let p = point(event)
        switch tool {
        case .select:
            grip = selected.flatMap { s in
                drawing.marks.indices.contains(s) ? drawing.marks[s].handles.firstIndex { hypot($0.x - p.x, $0.y - p.y) < 9 / zoom } : nil
            }
            if grip == nil { selected = hit(p) }
            if event.clickCount == 2, let s = selected, drawing.marks[s].tool == .text {
                let mark = drawing.marks[s]
                change { $0.marks.remove(at: s) }
                selected = nil
                liftedAt = undoStack.count
                edit(at: mark.a, text: mark.text, color: mark.color, size: mark.size)
                return
            }
            dragFrom = p
            beforeDrag = drawing
            needsDisplay = true
        case .text:
            if !hadText { edit(at: CGPoint(x: p.x, y: p.y - 12 * size), text: "", color: color, size: size) }
        case .step:
            let next = (drawing.marks.filter { $0.tool == .step }.map(\.number).max() ?? 0) + 1
            change { $0.marks.append(Mark(tool: .step, a: p, b: p, color: color, number: next, size: size)) }
        default:
            draft = Mark(tool: tool, a: p, b: p, points: tool == .pen ? [p] : [], color: color, size: size)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = point(event)
        if tool == .select, let s = selected, let from = dragFrom {
            if let grip {
                // Dragging past the other side turns the shape over, so find which corner is being held now.
                drawing.marks[s].drag(handle: grip, to: p)
                self.grip = drawing.marks[s].handles.firstIndex(of: p) ?? grip
            } else {
                drawing.marks[s].move(p.x - from.x, p.y - from.y)
            }
            dragFrom = p
        } else if draft != nil {
            draft!.b = event.modifierFlags.contains(.shift) ? Self.straight(draft!, p) : p
            if draft!.tool == .pen { draft!.points.append(p) }
        }
        needsDisplay = true
    }

    /// With Shift, lines turn in steps of 45° and shapes get equal sides.
    private static func straight(_ m: Mark, _ p: CGPoint) -> CGPoint {
        let dx = p.x - m.a.x, dy = p.y - m.a.y
        if [.arrow, .line].contains(m.tool) {
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * .pi / 4, length = hypot(dx, dy)
            return CGPoint(x: m.a.x + cos(angle) * length, y: m.a.y + sin(angle) * length)
        }
        guard [.box, .oval].contains(m.tool) else { return p }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: m.a.x + (dx < 0 ? -side : side), y: m.a.y + (dy < 0 ? -side : side))
    }

    override func mouseUp(with event: NSEvent) {
        recordMove()
        dragFrom = nil
        grip = nil
        guard let mark = draft else { return }
        draft = nil
        needsDisplay = true
        if mark.tool == .crop {
            let r = mark.rect.intersection(drawing.crop).integral.intersection(drawing.crop)
            if r.width > 8, r.height > 8 { change { $0.crop = r } }
        } else if mark.tool == .pen ? mark.points.count > 1 : hypot(mark.a.x - mark.b.x, mark.a.y - mark.b.y) > 3 {
            change { $0.marks.append(mark) }
        }
    }

    // MARK: Text

    private func edit(at p: CGPoint, text: String, color: NSColor, size: CGFloat) {
        let f = NSTextField(string: text)
        f.font = Mark.font(size)
        f.textColor = color
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.delegate = self
        f.frame = CGRect(x: p.x - drawing.crop.minX - 2, y: p.y - drawing.crop.minY, width: max(160, bounds.maxX - (p.x - drawing.crop.minX)), height: 28 * size)
        addSubview(f)
        field = f
        window?.makeFirstResponder(f)
    }

    private func commitText() {
        guard let f = field else { return }
        field = nil
        let lifted = liftedAt
        liftedAt = nil
        let value = f.stringValue
        let wasTyping = f.currentEditor() != nil
        let origin = CGPoint(x: f.frame.minX + 2 + drawing.crop.minX, y: f.frame.minY + drawing.crop.minY)
        let tint = f.textColor ?? color, scale = (f.font?.pointSize ?? 20) / 20
        f.removeFromSuperview()
        if wasTyping { window?.makeFirstResponder(self) } // Otherwise ⌘C, ⌘Z and the tool keys stop working.
        guard !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let mark = Mark(tool: .text, a: origin, b: origin, color: tint, text: value, size: scale)
        if lifted == undoStack.count {
            // Lifting it out was already recorded, so the whole edit is one undo step.
            drawing.marks.append(mark)
            refresh()
        } else {
            change { $0.marks.append(mark) }
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard [#selector(insertNewline(_:)), #selector(insertTab(_:)), #selector(cancelOperation(_:))].contains(selector) else { return false }
        commitText()
        return true
    }

    override func keyDown(with event: NSEvent) {
        if [51, 117].contains(event.keyCode), let s = selected {
            selected = nil
            change { $0.marks.remove(at: s) }
        } else if event.keyCode == 53 {
            if draft != nil || selected != nil {
                draft = nil
                selected = nil
                needsDisplay = true
            } else {
                window?.performClose(nil)
            }
        } else if [36, 76].contains(event.keyCode) {
            onDone?()
        } else if let s = selected, let step = [123: (-1, 0), 124: (1, 0), 125: (0, 1), 126: (0, -1)][Int(event.keyCode)] {
            let far = event.modifierFlags.contains(.shift) ? 10 : 1
            change { $0.marks[s].move(CGFloat(step.0 * far), CGFloat(step.1 * far)) }
        } else if event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                  onKey?(event.charactersIgnoringModifiers?.lowercased() ?? "") == true {
            return
        } else {
            super.keyDown(with: event)
        }
    }
}
