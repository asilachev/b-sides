#if os(macOS) && DEBUG
import AppKit
import os

/// What a debug run's library window looks like, in the log, for checking a run without a
/// screenshot (#95, #96): the agent's shell can't record the screen.
///
/// - `-BSidesWindowSize <width>x<height>` sizes the window, to check the shelf at other sizes.
/// - The report says whether the window has a toolbar or a title, where the search field sits,
///   and every menu item with a shortcut, once per launch (#188).
enum MacDebugReport {
    private static let log = Logger(subsystem: "com.silachev.bsides", category: "mac")

    static func resize(_ window: NSWindow?) {
        guard let window, let size = UserDefaults.standard.string(forKey: "BSidesWindowSize") else { return }
        let parts = size.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return }
        window.setContentSize(NSSize(width: parts[0], height: parts[1]))
    }

    /// Whether this launch has logged its report: once per launch, not every time a library
    /// opens, since the menus don't change between libraries (#188).
    private static var hasReported = false

    static func window(_ window: NSWindow?) {
        guard !hasReported else { return }
        hasReported = true
        guard let window else {
            log.notice("Window report: no window")
            return
        }
        let toolbar = window.toolbar.map { toolbar in
            "visible \(toolbar.isVisible), items [\(toolbar.items.map(\.itemIdentifier.rawValue).joined(separator: ", "))]"
        } ?? "none"
        log.notice(
            """
            Window report: content \(Int(window.contentLayoutRect.width), privacy: .public)×\(Int(window.contentLayoutRect.height), privacy: .public) \
            in frame \(Int(window.frame.width), privacy: .public)×\(Int(window.frame.height), privacy: .public); \
            toolbar \(toolbar, privacy: .public); title visibility \(window.titleVisibility == .hidden ? "hidden" : "visible", privacy: .public); \
            transparent title bar \(window.titlebarAppearsTransparent, privacy: .public); \
            full-size content \(window.styleMask.contains(.fullSizeContentView), privacy: .public); \
            title bar height \(Int(window.frame.height - window.contentLayoutRect.height), privacy: .public)
            """)
        if let content = window.contentView {
            for field in views(of: NSSearchField.self, in: content) {
                let frame = field.convert(field.bounds, to: nil)
                let chain = sequence(first: field as NSView, next: \.superview).map { String(describing: type(of: $0)) }
                log.notice(
                    "Search field at x \(Int(frame.minX), privacy: .public), y from top \(Int(window.frame.height - frame.maxY), privacy: .public), \(Int(frame.width), privacy: .public) wide, in \(chain.prefix(8).joined(separator: " < "), privacy: .public)")
            }
            let rings = views(of: NSView.self, in: content).filter { $0.focusRingType == .exterior }
            log.notice("Views asking for an exterior focus ring: \(rings.count, privacy: .public)")
        }
        if let menu = NSApp.mainMenu {
            for line in shortcuts(in: menu, path: []) {
                log.notice("Menu shortcut: \(line, privacy: .public)")
            }
            // Every menu's items with their check marks, shortcut or not, such as Shuffle and
            // Repeat (#77), and the app, File, Window and Help menus the system fills in, for
            // checking the menu bar against Apple's HIG (#201).
            for item in menu.items {
                guard let submenu = item.submenu else { continue }
                // As if it were opening, so its items show what they would.
                submenu.delegate?.menuNeedsUpdate?(submenu)
                submenu.update()
                log.notice("Menu \(item.title, privacy: .public): \(outline(of: submenu), privacy: .public)")
            }
        }
    }

    /// `-BSidesSnapshot <file.png>` draws the window's content into a PNG at the screen's scale
    /// (#193): the real views, laid out as they show, without Screen Recording. AppKit's
    /// `cacheDisplay` may leave out what the system composites itself, such as the sidebar's
    /// glass.
    static func snapshot(_ window: NSWindow?) {
        guard let path = UserDefaults.standard.string(forKey: "BSidesSnapshot"), !path.isEmpty,
            let view = window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            log.error("Snapshot: couldn't encode the window")
            return
        }
        do {
            try png.write(to: URL(filePath: path))
            log.notice(
                "Snapshot: \(path, privacy: .public) \(bitmap.pixelsWide, privacy: .public)x\(bitmap.pixelsHigh, privacy: .public) of a \(Int(view.bounds.width), privacy: .public)×\(Int(view.bounds.height), privacy: .public) pt window")
        } catch {
            log.error("Snapshot: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func views<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
        var found: [T] = []
        if let match = view as? T { found.append(match) }
        for subview in view.subviews { found += views(of: type, in: subview) }
        return found
    }

    private static func shortcuts(in menu: NSMenu, path: [String]) -> [String] {
        var lines: [String] = []
        for item in menu.items {
            if let submenu = item.submenu {
                lines += shortcuts(in: submenu, path: path + [item.title])
            } else if !item.keyEquivalent.isEmpty {
                let flags = item.keyEquivalentModifierMask
                var keys = ""
                if flags.contains(.control) { keys += "⌃" }
                if flags.contains(.option) { keys += "⌥" }
                if flags.contains(.shift) { keys += "⇧" }
                if flags.contains(.command) { keys += "⌘" }
                keys += name(of: item.keyEquivalent)
                let state = item.isAlternate ? " (alternate)" : ""
                lines.append("\((path + [item.title]).joined(separator: " → ")) \(keys)\(state)")
            }
        }
        return lines
    }

    /// "Play, Shuffle ✓, Repeat [Off ✓, All, One]": a menu's items, separators and hidden items
    /// left out, an Option item marked "(alternate)".
    private static func outline(of menu: NSMenu) -> String {
        menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }.map { item in
            let check = item.state == .on ? " ✓" : ""
            let alternate = item.isAlternate ? " (alternate)" : ""
            let sub = item.submenu.map { " [\(outline(of: $0))]" } ?? ""
            return item.title + check + alternate + sub
        }.joined(separator: ", ")
    }

    private static func name(of key: String) -> String {
        switch key.unicodeScalars.first.map({ Int($0.value) }) {
        case NSLeftArrowFunctionKey: "←"
        case NSRightArrowFunctionKey: "→"
        case NSUpArrowFunctionKey: "↑"
        case NSDownArrowFunctionKey: "↓"
        case 0x20: "Space"
        case 0x0D, 0x03: "↩"
        default: key.uppercased()
        }
    }
}
#endif
