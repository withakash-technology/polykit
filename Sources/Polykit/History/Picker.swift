import AppKit

/// Searchable list used by both histories. Return opens, Delete removes, Esc closes.
@MainActor
final class Picker: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    struct Row {
        let id: UUID
        let title: String
        let detail: String
        let image: URL?
        let searchText: String
        let symbol: String
        var tint: NSColor?
    }

    private static var current: Picker?

    private let panel: NSPanel
    private let search = NSSearchField()
    private let table = PickerTable()
    private let empty = NSStackView()
    private let emptyLabel = Theme.label("", 13, .regular, .secondaryLabelColor)
    private let load: () -> [Row]
    private let onPick: (UUID) -> Void
    private let onDelete: (UUID) -> Void
    private let emptyText: String
    private let big: Bool
    private var rows: [Row] = []
    private let thumbnails = NSCache<NSURL, NSImage>()

    static func show(title: String, emptyText: String, pickLabel: String, big: Bool, load: @escaping () -> [Row],
                     onPick: @escaping (UUID) -> Void, onDelete: @escaping (UUID) -> Void) {
        let wasOpen = current?.panel.title == title
        current?.panel.close()
        if wasOpen { return }   // The same shortcut closes it again.
        let picker = Picker(title: title, emptyText: emptyText, pickLabel: pickLabel, big: big, load: load, onPick: onPick, onDelete: onDelete)
        current = picker
        picker.panel.makeKeyAndOrderFront(nil)
        picker.panel.makeFirstResponder(picker.search)
    }

    init(title: String, emptyText: String, pickLabel: String, big: Bool, load: @escaping () -> [Row],
         onPick: @escaping (UUID) -> Void, onDelete: @escaping (UUID) -> Void) {
        self.load = load
        self.onPick = onPick
        self.onDelete = onDelete
        self.emptyText = emptyText
        self.big = big
        let area = NSScreen.underPointer.visibleFrame
        let size = CGSize(width: 480, height: 520)
        panel = KeyPanel(contentRect: CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height),
                         styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        panel.title = title
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        for b in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = true }
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = CGSize(width: 340, height: 260)
        panel.delegate = self

        search.placeholderString = big ? "Search words inside screenshots" : "Search what you copied"
        search.controlSize = .large
        search.font = .systemFont(ofSize: 14)
        search.delegate = self
        let column = NSTableColumn(identifier: .init("row"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = big ? 80 : 50
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(pick)
        table.onReturn = { [weak self] in self?.pick() }
        table.onDelete = { [weak self] in self?.deleteSelected() }
        table.onEscape = { [weak self] in self?.panel.close() }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        let hints = [("↩", pickLabel), ("⌘⌫", "Delete"), ("esc", "Close")].map {
            Theme.row([KeyCap($0.0), Theme.label($0.1, 11, .regular, .secondaryLabelColor)], spacing: 5)
        }
        let footer = Theme.row(hints, spacing: 14)
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byWordWrapping
        empty.setViews([Theme.icon(big ? "photo.on.rectangle" : "doc.on.clipboard", 28, .tertiaryLabelColor), emptyLabel], in: .center)
        empty.orientation = .vertical
        empty.spacing = 10

        let content = NSView()
        for v in [search, scroll, footer, empty] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: content.topAnchor, constant: 40),
            search.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            search.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            empty.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -48),
        ])
        panel.contentView = content
        reload(select: 0)
    }

    var contentView: NSView { panel.contentView! }

    private func reload(select index: Int) {
        let q = search.stringValue.trimmingCharacters(in: .whitespaces)
        let all = load()
        rows = q.isEmpty ? all : all.filter { $0.searchText.localizedCaseInsensitiveContains(q) }
        table.reloadData()
        emptyLabel.stringValue = all.isEmpty ? emptyText : "No matches"
        empty.isHidden = !rows.isEmpty
        if !rows.isEmpty {
            let i = min(max(index, 0), rows.count - 1)
            table.selectRowIndexes([i], byExtendingSelection: false)
            table.scrollRowToVisible(i)
        }
    }

    @objc private func pick() {
        guard rows.indices.contains(table.selectedRow) else { return }
        let id = rows[table.selectedRow].id
        panel.close()
        onPick(id)
    }

    private func deleteSelected() {
        let i = table.selectedRow
        guard rows.indices.contains(i) else { return }
        onDelete(rows[i].id)
        reload(select: i)
    }

    func controlTextDidChange(_ note: Notification) { reload(select: 0) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.insertNewline(_:)): pick()
        case #selector(NSResponder.cancelOperation(_:)): panel.close()
        // With text in the field, ⌘⌫ keeps its usual meaning and clears the text.
        case #selector(NSResponder.deleteToBeginningOfLine(_:)) where search.stringValue.isEmpty: deleteSelected()
        default: return false
        }
        return true
    }

    private func move(_ by: Int) {
        guard !rows.isEmpty else { return }
        let i = min(max(table.selectedRow + by, 0), rows.count - 1)
        table.selectRowIndexes([i], byExtendingSelection: false)
        table.scrollRowToVisible(i)
    }

    func windowWillClose(_ notification: Notification) {
        guard Self.current === self else { return }
        Self.current = nil
        DispatchQueue.main.async { withExtendedLifetime(self) {} }   // Whoever closed it may still be using it.
    }

    func windowDidResignKey(_ notification: Notification) { if Self.current === self { panel.close() } }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let data = rows[row]
        let texts = Theme.column([Theme.label(data.title), Theme.label(data.detail, 11, .regular, .secondaryLabelColor)], spacing: 2)
        let size = big ? CGSize(width: 104, height: 64) : CGSize(width: 34, height: 34)
        let lead = Card(frame: .zero)
        lead.radius = big ? 6 : 8
        if let url = data.image, let image = thumbnail(url) {
            let view = NSImageView(image: image)
            view.imageScaling = .scaleProportionallyUpOrDown
            lead.pin(view, 3, 3)
            lead.outline = Theme.line
        } else {
            let icon = Theme.icon(data.symbol, data.tint == nil ? 14 : 20, data.tint ?? Theme.accent)
            lead.pin(icon)
        }
        lead.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        lead.heightAnchor.constraint(equalToConstant: size.height).isActive = true
        let stack = Theme.row([lead, texts], spacing: 12)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        return stack
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { PickerRow() }

    private func thumbnail(_ url: URL) -> NSImage? {
        if let hit = thumbnails.object(forKey: url as NSURL) { return hit }
        guard let image = Output.thumbnail(url, pixels: 220) else { return nil }
        thumbnails.setObject(image, forKey: url as NSURL)
        return image
    }

    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}

/// Soft selection, so the text keeps its normal color and stays readable.
private final class PickerRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 10.5, dy: 1.5), xRadius: 9, yRadius: 9)
        Theme.brand.withAlphaComponent(0.16).setFill()
        path.fill()
        Theme.brand.withAlphaComponent(0.6).setStroke()
        path.stroke()
    }
}

private final class PickerTable: NSTableView {
    var onReturn: (() -> Void)?
    var onDelete: (() -> Void)?
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: onReturn?()
        case 51, 117: onDelete?()
        case 53: onEscape?()
        default: super.keyDown(with: event)
        }
    }
}
