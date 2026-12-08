#if os(macOS)
import AppKit
import BSidesKit
import SwiftUI

/// The list of artists, or of genres and styles, beside their shelf (#107), as an `NSTableView`
/// with fixed row heights. SwiftUI's `List` laid out each row's height on its own, which took a
/// fifth of opening Artists or Genres & styles (#156). It looks as the inset list did: section
/// heads that stay at the top, a row per entry with its count in the mono face, and the rounded
/// selection.
struct MacBrowseList: NSViewRepresentable {
    enum Item: Equatable {
        /// A section's head, such as "Genres".
        case head(String)
        case entry(id: String, name: String, meta: String)
        /// A line that can't be chosen, such as "No styles in this library".
        case note(String)
    }

    let items: [Item]
    let accessibilityLabel: String
    @Binding var chosen: String?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.style = .inset
        table.headerView = nil
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = .solidHorizontalGridLineMask
        table.floatsGroupRows = true
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel(accessibilityLabel)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        context.coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        context.coordinator.update(self, firstTime: true)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self, firstTime: false)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        weak var table: NSTableView?
        private var parent: MacBrowseList?
        private var items: [Item] = []
        private var chosen: String?
        private var applying = false

        func update(_ parent: MacBrowseList, firstTime: Bool) {
            self.parent = parent
            guard let table else { return }
            applying = true
            defer { applying = false }
            let itemsChanged = firstTime || parent.items != items
            if itemsChanged {
                items = parent.items
                table.reloadData()
            }
            if itemsChanged || parent.chosen != chosen {
                chosen = parent.chosen
                let row = items.firstIndex { item in
                    if case .entry(let id, _, _) = item { id == chosen } else { false }
                }
                if let row {
                    if table.selectedRow != row {
                        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    }
                    if firstTime {
                        // Once the table is laid out, so the list opens at its top when the
                        // entry is in the first screenful.
                        DispatchQueue.main.async { [weak table] in
                            guard let table, let scroll = table.enclosingScrollView else { return }
                            // From the top, under the window's toolbar, as the list opened.
                            scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
                            scroll.reflectScrolledClipView(scroll.contentView)
                            if !table.visibleRect.contains(table.rect(ofRow: row)) { table.scrollRowToVisible(row) }
                        }
                    } else if !table.visibleRect.contains(table.rect(ofRow: row)) {
                        table.scrollRowToVisible(row)
                    }
                } else if table.selectedRow >= 0 {
                    table.deselectAll(nil)
                }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
            if case .head = items[row] { true } else { false }
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            // The heads' rows are spaced to put their entries where the list's sections did;
            // the inset style leaves a gap above a later head itself.
            if case .head = items[row] { return row == 0 ? 58 : 28 }
            return 24
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            if case .entry = items[row] { true } else { false }
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            nil
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            guard items.indices.contains(row) else { return nil }
            let view = tableView.makeView(withIdentifier: BrowseRowView.identifier, owner: nil) as? BrowseRowView
                ?? BrowseRowView()
            view.item = items[row]
            view.isFirstHead = row == 0
            view.needsDisplay = true
            return view
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applying, let table, items.indices.contains(table.selectedRow),
                case .entry(let id, _, _) = items[table.selectedRow]
            else { return }
            chosen = id
            parent?.chosen = id
        }
    }
}

/// A row of the list, drawn: the name in the ink at 13 pt and the count in the mono face at
/// 9.5 pt, upper case and tracked, in the third ink; a head in the second ink, semibold.
private final class BrowseRowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("browse")

    var item: MacBrowseList.Item = .note("") {
        didSet {
            switch item {
            case .head(let text), .note(let text): setAccessibilityLabel(text)
            case .entry(_, let name, let meta): setAccessibilityLabel("\(name), \(meta)")
            }
        }
    }

    var isFirstHead = false

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Rows are made in code") }

    private static func attributes(_ font: NSFont, _ color: NSColor, kern: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph, .kern: kern]
    }

    private static let name = attributes(.systemFont(ofSize: 13), NSColor(Palette.ink))
    private static let note = attributes(.systemFont(ofSize: 13), NSColor(Palette.ink3))
    private static let head = attributes(.systemFont(ofSize: 13, weight: .semibold), .secondaryLabelColor)
    private static let meta: [NSAttributedString.Key: Any] = {
        let face = AppFonts.monoMedium
        let font = AppFonts.isAvailable(face) ? NSFont(name: face.postScriptName, size: 9.5) : nil
        return attributes(font ?? .monospacedSystemFont(ofSize: 9.5, weight: .medium), NSColor(Palette.ink3), kern: 0.8)
    }()

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let bounds = self.bounds.insetBy(dx: 16, dy: 0)
        switch item {
        case .head(let text):
            // Near the bottom of the head's row, over its first entry; the first head, which
            // stays at the top, sits higher, clear of its line.
            let lift: CGFloat = isFirstHead ? 54 : 24
            draw(text, Self.head, in: NSRect(x: bounds.minX, y: bounds.maxY - lift, width: bounds.width, height: 20))
        case .note(let text):
            draw(text, Self.note, in: bounds)
        case .entry(_, let name, let meta):
            let count = NSAttributedString(string: meta.uppercased(), attributes: Self.meta)
            let countWidth = ceil(count.size().width)
            draw(count, in: NSRect(x: bounds.maxX - countWidth, y: bounds.minY, width: countWidth, height: bounds.height))
            draw(name, Self.name, in: NSRect(
                x: bounds.minX, y: bounds.minY, width: max(0, bounds.width - countWidth - 8), height: bounds.height))
        }
    }

    private func draw(_ text: String, _ attributes: [NSAttributedString.Key: Any], in rect: NSRect) {
        draw(NSAttributedString(string: text, attributes: attributes), in: rect)
    }

    /// One line, centred in `rect` from top to bottom.
    private func draw(_ string: NSAttributedString, in rect: NSRect) {
        let height = ceil(string.size().height)
        let line = NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
        string.draw(with: line, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
#endif
