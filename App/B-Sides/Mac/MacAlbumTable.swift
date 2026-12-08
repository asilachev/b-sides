#if os(macOS)
import AppKit
import BSidesKit
import SwiftUI

/// The list view's table (#108), as an `NSTableView` with fixed row heights. SwiftUI's `Table`
/// visited all 10,000 rows on every update and laid out each visible row's height on its own,
/// so opening the list took about 300 ms and leaving it about 250 (#156). This one builds only
/// the rows on screen and looks the same: the inset style, the column heads that sort, the
/// selection shared with the shelf, a double click or Return to play, and Play in the context
/// menu.
struct MacAlbumTable: NSViewRepresentable {
    /// In the order shown.
    let rows: [AlbumRow]
    let selectedID: String?
    /// Albums that can't play now are dimmed (#134).
    let availability: OfflineAvailability?
    /// For the download in a row's menu (#150).
    let playback: AppPlayback?
    let select: (String) -> Void
    let play: (String) -> Void
    /// The album of a row, for its download.
    let album: (String) -> ShelfAlbum?
    @Binding var sort: AlbumListSort?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = AlbumTableView()
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = .solidHorizontalGridLineMask
        table.backgroundColor = .clear
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.allowsColumnReordering = false
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        for spec in Column.all {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.column.rawValue))
            column.title = spec.column.name
            column.minWidth = spec.min
            column.width = spec.ideal
            column.maxWidth = spec.max
            column.sortDescriptorPrototype = NSSortDescriptor(
                key: spec.column.rawValue, ascending: spec.column.firstAscending)
            table.addTableColumn(column)
        }
        let coordinator = context.coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        table.onReturn = { [weak coordinator] in coordinator?.playSelected() }
        let menu = NSMenu()
        menu.delegate = coordinator
        table.menu = menu
        coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        coordinator.update(self, firstTime: true)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self, firstTime: false)
    }

    /// The columns, with the widths the SwiftUI table had.
    struct Column {
        let column: AlbumColumn
        let min: CGFloat
        let ideal: CGFloat
        let max: CGFloat

        static let all = [
            Column(column: .title, min: 140, ideal: 240, max: .greatestFiniteMagnitude),
            Column(column: .artist, min: 100, ideal: 180, max: .greatestFiniteMagnitude),
            Column(column: .year, min: 44, ideal: 52, max: 70),
            Column(column: .genre, min: 70, ideal: 120, max: .greatestFiniteMagnitude),
            Column(column: .tracks, min: 44, ideal: 52, max: 70),
            Column(column: .added, min: 80, ideal: 100, max: 130),
            Column(column: .plays, min: 40, ideal: 48, max: 70),
        ]
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        weak var table: NSTableView?
        private var parent: MacAlbumTable?
        private var rows: [AlbumRow] = []
        private var selectedID: String?
        private var availability: OfflineAvailability?
        /// Set while the table is told what SwiftUI already knows, so its callbacks don't echo it
        /// back.
        private var applying = false

        func update(_ parent: MacAlbumTable, firstTime: Bool) {
            self.parent = parent
            guard let table else { return }
            applying = true
            defer { applying = false }

            let descriptors = parent.sort.map {
                [NSSortDescriptor(key: $0.column.rawValue, ascending: $0.ascending)]
            } ?? []
            if table.sortDescriptors != descriptors { table.sortDescriptors = descriptors }

            // The same array comes back from `ShelfCache` until the rows or the sort change, so
            // this is usually a pointer comparison (#149).
            let rowsChanged = firstTime || parent.rows != rows
            if rowsChanged {
                rows = parent.rows
                table.reloadData()
            } else if parent.availability != availability {
                let availability = parent.availability, rows = rows
                table.enumerateAvailableRowViews { view, row in
                    guard let view = view as? AlbumRowView, rows.indices.contains(row) else { return }
                    view.isDimmed = !(availability?.canPlay(album: rows[row].id) ?? true)
                }
            }
            availability = parent.availability

            if rowsChanged || parent.selectedID != selectedID {
                selectedID = parent.selectedID
                let row = selectedID.flatMap { id in rows.firstIndex { $0.id == id } }
                if let row {
                    if table.selectedRow != row {
                        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    }
                    if firstTime {
                        // As the SwiftUI table did, open with the selection in the middle.
                        DispatchQueue.main.async { [weak self] in self?.center(row) }
                    } else {
                        table.scrollRowToVisible(row)
                    }
                } else if table.selectedRow >= 0 {
                    table.deselectAll(nil)
                }
            }
            if firstTime {
                // The list takes the keys when it opens, as the SwiftUI table did: the arrows,
                // Return, and Space for Play/Pause (#151).
                DispatchQueue.main.async { [weak table] in table?.window?.makeFirstResponder(table) }
            }
        }

        private func center(_ row: Int) {
            guard let table, let clip = table.enclosingScrollView?.contentView, row < table.numberOfRows
            else { return }
            let rect = table.rect(ofRow: row)
            let y = max(0, min(rect.midY - clip.bounds.height / 2, table.bounds.height - clip.bounds.height))
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
            table.enclosingScrollView?.reflectScrolledClipView(clip)
        }

        // MARK: Data

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        /// No cell views: each row draws its own text (`AlbumRowView`). Seven text fields a row
        /// cost AppKit more to set up, and to add to the key view loop, than the table's whole
        /// layout (#156).
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            nil
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            guard rows.indices.contains(row) else { return nil }
            let view = tableView.makeView(withIdentifier: AlbumRowView.identifier, owner: nil) as? AlbumRowView
                ?? AlbumRowView()
            let album = rows[row]
            view.texts = AlbumColumn.allCases.map { Self.text(album, $0) }
            view.isDimmed = !(availability?.canPlay(album: album.id) ?? true)
            view.needsDisplay = true
            return view
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            table?.enumerateAvailableRowViews { view, _ in view.needsDisplay = true }
        }

        private static let added = Date.FormatStyle.dateTime.year().month(.abbreviated).day()

        private static func text(_ row: AlbumRow, _ column: AlbumColumn) -> String {
            switch column {
            case .title: row.title
            case .artist: row.artist
            case .year: row.year.map(String.init) ?? ""
            case .genre: row.genre ?? ""
            case .tracks: row.trackCount.map(String.init) ?? ""
            case .added: row.addedAt?.formatted(added) ?? ""
            case .plays: String(row.playCount)
            }
        }

        // MARK: Choices

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applying, let table, rows.indices.contains(table.selectedRow) else { return }
            let id = rows[table.selectedRow].id
            selectedID = id
            parent?.select(id)
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !applying else { return }
            // A click on a head: that column, or the same one turned round, as the Mac's tables do.
            let first = tableView.sortDescriptors.first
            parent?.sort = first.flatMap { descriptor in
                descriptor.key.flatMap(AlbumColumn.init(rawValue:)).map {
                    AlbumListSort(column: $0, ascending: descriptor.ascending)
                }
            }
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            guard rows.indices.contains(sender.clickedRow) else { return }
            parent?.play(rows[sender.clickedRow].id)
        }

        func playSelected() {
            guard let table, rows.indices.contains(table.selectedRow) else { return }
            parent?.play(rows[table.selectedRow].id)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, rows.indices.contains(table.clickedRow) else { return }
            let id = rows[table.clickedRow].id
            menu.autoenablesItems = false
            menu.addItem(item("Play", symbol: "play.fill", id: id, action: #selector(playClicked(_:))))
            // The album's download, as `AlbumDownloadMenuItem` offers it (#150).
            guard let playback = parent?.playback, parent?.album(id) != nil else { return }
            menu.addItem(.separator())
            if let status = playback.offline.status(album: id) {
                menu.addItem(item(
                    status.isComplete ? "Remove Download" : "Cancel Download",
                    symbol: status.isComplete ? "trash" : "xmark.circle", id: id,
                    action: #selector(removeDownloadClicked(_:))))
            } else {
                let download = item("Download", symbol: "arrow.down.circle", id: id, action: #selector(downloadClicked(_:)))
                // A new download needs the server, for the album's tracks.
                download.isEnabled = playback.canDownload
                menu.addItem(download)
            }
        }

        private func item(_ title: String, symbol: String, id: String, action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.representedObject = id
            return item
        }

        @objc private func playClicked(_ item: NSMenuItem) {
            if let id = item.representedObject as? String { parent?.play(id) }
        }

        @objc private func downloadClicked(_ item: NSMenuItem) {
            guard let id = item.representedObject as? String, let album = parent?.album(id),
                let playback = parent?.playback
            else { return }
            Task { await playback.download(album) }
        }

        @objc private func removeDownloadClicked(_ item: NSMenuItem) {
            guard let id = item.representedObject as? String, let playback = parent?.playback else { return }
            Task { await playback.offline.removeDownload(album: id) }
        }
    }
}

/// Return plays the selected album, as the SwiftUI table's primary action did.
private final class AlbumTableView: NSTableView {
    var onReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
        } else {
            super.keyDown(with: event)
        }
    }
}

/// A row of the table, drawing its columns' text in the faces the SwiftUI table used: the title
/// in medium ink, the artist and genre in the second ink, numbers and dates in IBM Plex Mono 11.
/// The title and artist dim for an album that can't play now (#134).
private final class AlbumRowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("album")

    var texts: [String] = [] {
        didSet { setAccessibilityLabel(texts.filter { !$0.isEmpty }.joined(separator: ", ")) }
    }
    var isDimmed = false {
        didSet { if isDimmed != oldValue { needsDisplay = true } }
    }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Rows are made in code") }

    private static let title = attributes(.systemFont(ofSize: NSFont.systemFontSize, weight: .medium), Palette.ink)
    private static let plain = attributes(.systemFont(ofSize: NSFont.systemFontSize), Palette.ink2)
    private static let mono: [NSAttributedString.Key: Any] = {
        let face = AppFonts.monoRegular
        let font = AppFonts.isAvailable(face) ? NSFont(name: face.postScriptName, size: 11) : nil
        return attributes(font ?? .monospacedSystemFont(ofSize: 11, weight: .regular), Palette.ink2)
    }()

    private static func attributes(_ font: NSFont, _ color: Color) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return [.font: font, .foregroundColor: NSColor(color), .paragraphStyle: paragraph]
    }

    private static func style(_ column: AlbumColumn) -> [NSAttributedString.Key: Any] {
        switch column {
        case .title: title
        case .artist, .genre: plain
        case .year, .tracks, .added, .plays: mono
        }
    }

    /// The background and the selection, then the text on top.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let table = superview as? NSTableView else { return }
        let row = table.row(for: self)
        guard row >= 0 else { return }
        for (index, column) in AlbumColumn.allCases.enumerated()
        where index < texts.count && index < table.numberOfColumns && !texts[index].isEmpty {
            var cell = convert(table.frameOfCell(atColumn: index, row: row), from: table)
            cell.size.width -= 2
            guard cell.intersects(dirtyRect) else { continue }
            var attributes = Self.style(column)
            if isDimmed, column == .title || column == .artist,
                let color = attributes[.foregroundColor] as? NSColor {
                attributes[.foregroundColor] = color.withAlphaComponent(OfflineAvailability.dimmedOpacity)
            }
            let string = NSAttributedString(string: texts[index], attributes: attributes)
            let height = ceil(string.size().height)
            let line = NSRect(x: cell.minX, y: cell.midY - height / 2, width: cell.width, height: height)
            string.draw(with: line, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}
#endif
