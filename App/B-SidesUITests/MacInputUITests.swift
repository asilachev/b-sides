import XCTest

/// Scripted checks for the Mac window's input (#71): the hover tip, the wheel and a drag, the
/// keys in docs/design.md → On the Mac → Keys, search, Settings and the mini player.
///
/// Each test launches its own debug build on the demo library, isolated in a fresh folder
/// (AGENTS.md → Running the app). `scripts/ui-tests` builds the app under its own bundle id, so
/// launching it never quits the owner's B-Sides. The UI test runner needs the Mac's Automation
/// Mode, which GitHub's runner has and a personal Mac asks a password for; CI runs them in the
/// `ui-tests` job.
///
/// They find the shelf by its identifier `shelf` and read the middle album, "title, artist",
/// from the text `shelf.middle` that a debug run shows under `-BSidesUITesting YES`: XCUITest
/// reads the shelf's own accessibility value as empty on the Mac.
final class MacInputUITests: XCTestCase {
    /// Long enough for a roll to land (`ShelfJump` takes at most 0.7 s) on a slow runner.
    private let timeout: TimeInterval = 10

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: The shelf

    @MainActor
    func testArrowKeysRollTheShelfARecord() throws {
        let app = try launch()
        let start = try middle(app)
        app.typeKey(.rightArrow, modifierFlags: [])
        let next = try waitForChange(app, from: start)
        app.typeKey(.leftArrow, modifierFlags: [])
        try waitFor(app, toShow: start)
        XCTAssertNotEqual(next, start)
    }

    @MainActor
    func testTheWheelRollsTheShelf() throws {
        let app = try launch()
        let shelf = self.shelf(app)
        // Off the first record, so the wheel can roll either way.
        let first = try middle(app)
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: [])
        let start = try waitForChange(app, from: first)
        try waitFor(app, toSettle: start)
        let settled = try middle(app)
        shelf.scroll(byDeltaX: 0, deltaY: -150)
        let rolled = try waitForChange(app, from: settled)
        try waitFor(app, toSettle: rolled)
        let there = try middle(app)
        shelf.scroll(byDeltaX: 0, deltaY: 150)
        _ = try waitForChange(app, from: there)
    }

    @MainActor
    func testADragRollsTheShelf() throws {
        let app = try launch()
        let shelf = self.shelf(app)
        let start = try middle(app)
        let from = shelf.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        let to = shelf.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        from.click(forDuration: 0.2, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
        _ = try waitForChange(app, from: start)
    }

    @MainActor
    func testAClickOnAnotherRecordRollsItToTheMiddle() throws {
        let app = try launch()
        let shelf = self.shelf(app)
        let start = try middle(app)
        shelf.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).click()
        _ = try waitForChange(app, from: start)
    }

    @MainActor
    func testHoverShowsTheAlbumInATip() throws {
        let app = try launch()
        let shelf = self.shelf(app)
        let middleAlbum = try middle(app)
        let tip = app.descendants(matching: .any)["shelf.hoverTip"]

        // The middle record: its title, and Return to play it (#151).
        shelf.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover()
        XCTAssertTrue(tip.waitForExistence(timeout: timeout), "No hover tip over the middle record")
        let title = String(middleAlbum.split(separator: ",").first ?? "")
        XCTAssertTrue(
            wait { text(of: tip).contains(title) && text(of: tip).contains("RETURN TO PLAY") },
            "Tip “\(text(of: tip))” over the middle record doesn't name “\(title)” and Return")

        // Another record: a click selects it.
        shelf.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).hover()
        XCTAssertTrue(
            wait { tip.exists && text(of: tip).contains("CLICK TO SELECT") },
            "Tip over another record: \(tip.exists ? text(of: tip) : "none")")
    }

    // MARK: Playing

    /// Away from the shelf, Space plays, then pauses (#151): here in the mini player, which has
    /// no shelf to give Space to the album card.
    @MainActor
    func testSpacePlaysAndPausesAwayFromTheShelf() throws {
        let app = try launch()
        // Something to play first: Return plays the middle album, then the mini player opens.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.menuBars.menuItems["Pause"].waitForExistence(timeout: timeout), "Return didn't play")
        app.typeKey("m", modifierFlags: [.shift, .command])
        XCTAssertTrue(app.windows["Mini Player"].waitForExistence(timeout: timeout))
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(app.menuBars.menuItems["Play"].waitForExistence(timeout: timeout), "Space didn't pause")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(app.menuBars.menuItems["Pause"].waitForExistence(timeout: timeout), "Space didn't play")
    }

    /// With the shelf focused Space opens the card, and Play/Pause stays a click away in the
    /// Controls menu (#151).
    @MainActor
    func testPlayStaysInTheControlsMenuWithTheShelfFocused() throws {
        let app = try launch()
        let controls = app.menuBars.menuBarItems["Controls"]
        controls.click()
        let play = controls.menuItems["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 2), "No Play in the Controls menu")
        play.click()
        XCTAssertTrue(app.menuBars.menuItems["Pause"].waitForExistence(timeout: timeout), "Play in the menu didn't play")
        XCTAssertFalse(albumCard(app).exists, "Play in the menu opened the album card")
    }

    @MainActor
    func testReturnPlaysTheMiddleAlbum() throws {
        let app = try launch()
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.menuBars.menuItems["Pause"].waitForExistence(timeout: timeout), "Return didn't play")
    }

    /// A click in the sidebar takes the focus from the shelf; Return still plays its middle album
    /// (#151: it used to go nowhere).
    @MainActor
    func testReturnPlaysAfterTheSidebarTookTheFocus() throws {
        let app = try launch()
        try focusTheSidebar(app)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(
            app.menuBars.menuItems["Pause"].waitForExistence(timeout: timeout),
            "Return didn't play with the focus in the sidebar")
    }

    // MARK: The album card

    /// Space on the shelf opens the middle album's card; ← and → step the shelf with it open and
    /// the card follows; Space and Esc close it; Return plays from it (#151).
    @MainActor
    func testSpaceOpensTheAlbumCardThatFollowsTheShelf() throws {
        let app = try launch()
        let card = albumCard(app)
        let start = try middle(app)
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(card.waitForExistence(timeout: timeout), "Space didn't open the album card")
        XCTAssertFalse(app.menuBars.menuItems["Pause"].exists, "Space on the shelf played")
        try waitForCard(app, toShow: start)

        app.typeKey(.rightArrow, modifierFlags: [])
        let next = try waitForChange(app, from: start)
        try waitForCard(app, toShow: next)
        app.typeKey(.leftArrow, modifierFlags: [])
        try waitFor(app, toShow: start)
        try waitForCard(app, toShow: start)

        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(wait { !card.exists }, "Space didn't close the album card")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(card.waitForExistence(timeout: timeout), "Space didn't open the card again")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(wait { !card.exists }, "Esc didn't close the album card")

        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(card.waitForExistence(timeout: timeout))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(
            app.menuBars.menuItems["Pause"].waitForExistence(timeout: timeout), "Return didn't play from the card")
    }

    @MainActor
    func testCommandLGoesBackToTheCurrentSong() throws {
        let app = try launch()
        let shelf = self.shelf(app)
        let playing = try middle(app)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.menuBars.menuItems["Pause"].waitForExistence(timeout: timeout))
        // Away from the playing album, then back with ⌘L.
        shelf.click()
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: [])
        _ = try waitForChange(app, from: playing)
        app.typeKey("l", modifierFlags: .command)
        try waitFor(app, toShow: playing)
    }

    // MARK: Downloads

    /// A right-click on a record offers Download, then Remove Download once it's on disk (#150).
    @MainActor
    func testTheShelfsMenuDownloadsAnAlbum() throws {
        let app = try launch()
        let shelf = self.shelf(app)
        let record = shelf.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        record.rightClick()
        let download = app.menuItems["Download"].firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: timeout), "No Download in the record's menu")
        XCTAssertTrue(download.isEnabled, "Download is disabled in the demo")
        download.click()
        // Once started, the menu offers to cancel it, then to remove it when it's on disk.
        XCTAssertTrue(
            wait {
                record.rightClick()
                let started = ["Remove Download", "Cancel Download"].contains {
                    app.menuItems[$0].firstMatch.waitForExistence(timeout: 1)
                }
                app.typeKey(.escape, modifierFlags: [])
                return started
            }, "The record's menu never offered to cancel or remove the download")
    }

    /// The cards in the grid under the shelf have the same menu (#150).
    @MainActor
    func testAGridCardsMenuOffersDownload() throws {
        let app = try launch()
        let card = app.descendants(matching: .any)["shelf.gridCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: timeout), "No card in the grid under the shelf")
        card.rightClick()
        XCTAssertTrue(app.menuItems["Download"].firstMatch.waitForExistence(timeout: timeout), "No Download in the card's menu")
        XCTAssertTrue(app.menuItems["Play"].firstMatch.exists, "No Play in the card's menu")
        app.typeKey(.escape, modifierFlags: [])
    }

    // MARK: Search

    @MainActor
    func testCommandKSearchesAndTypingStaysInTheField() throws {
        let app = try launch()
        try search(app, with: "k", for: "wild owls")
        // Typing a space didn't play: plain keys stand aside while the field is typed in.
        XCTAssertFalse(app.menuBars.menuItems["Pause"].exists, "Typing in the search field played")
    }

    @MainActor
    func testCommandFFindsTheSameWay() throws {
        let app = try launch()
        try search(app, with: "f", for: "cass brightwater")
    }

    // MARK: Windows and panes

    @MainActor
    func testTheSidebarAndInspectorToggle() throws {
        let app = try launch()
        let search = app.searchFields.firstMatch
        let albumPane = app.buttons["Album"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: timeout))
        XCTAssertTrue(albumPane.exists)

        app.typeKey("s", modifierFlags: [.option, .command])
        XCTAssertTrue(wait { !search.isHittable }, "⌥⌘S didn't hide the sidebar")
        app.typeKey("s", modifierFlags: [.option, .command])
        XCTAssertTrue(wait { search.isHittable }, "⌥⌘S didn't show the sidebar")

        app.typeKey("i", modifierFlags: [.option, .command])
        XCTAssertTrue(wait { !albumPane.exists || !albumPane.isHittable }, "⌥⌘I didn't hide the inspector")
        app.typeKey("i", modifierFlags: [.option, .command])
        XCTAssertTrue(wait { albumPane.exists && albumPane.isHittable }, "⌥⌘I didn't show the inspector")
    }

    /// While the inspector is hidden, a floating button at the top right of the main area brings
    /// it back (#152).
    @MainActor
    func testAButtonBringsBackTheHiddenInspector() throws {
        let app = try launch()
        let albumPane = app.buttons["Album"].firstMatch
        let show = app.descendants(matching: .any)["showInspector"].firstMatch
        XCTAssertTrue(albumPane.waitForExistence(timeout: timeout))
        XCTAssertFalse(show.exists, "The button showed with the inspector open")

        app.typeKey("i", modifierFlags: [.option, .command])
        XCTAssertTrue(show.waitForExistence(timeout: timeout), "No button to bring back the hidden inspector")
        XCTAssertTrue(show.isHittable)
        // Top right of the main area, above the sort chips and the view switch.
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(show.frame.midX, window.midX, "The button isn't on the right")
        XCTAssertLessThan(show.frame.minY - window.minY, 90, "The button isn't at the top")
        show.click()
        XCTAssertTrue(wait { albumPane.exists && albumPane.isHittable }, "The button didn't bring back the inspector")
        XCTAssertTrue(wait { !show.exists }, "The button stayed with the inspector back")
    }

    @MainActor
    func testShiftCommandMOpensTheMiniPlayer() throws {
        let app = try launch()
        app.typeKey("m", modifierFlags: [.shift, .command])
        XCTAssertTrue(app.windows["Mini Player"].waitForExistence(timeout: timeout))
    }

    @MainActor
    func testCommandCommaOpensSettings() throws {
        let app = try launch()
        let windows = app.windows.count
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(wait { app.windows.count > windows }, "⌘, opened no window")
        // The demo is open, so Settings shows its form rather than "Not Signed In".
        XCTAssertFalse(app.staticTexts["Not Signed In"].exists)
    }

    /// Every row of docs/design.md → On the Mac → Keys is in its menu (#96).
    @MainActor
    func testEveryShortcutIsInItsMenu() throws {
        let app = try launch()
        let table: [(menu: String, items: [String])] = [
            ("Controls", [
                "Previous Album", "Next Album", "Play Album", "Show Album Card", "Play", "Previous", "Next",
                "Back 10 Seconds", "Forward 10 Seconds", "Volume Up", "Volume Down", "Go to Current Song",
            ]),
            ("Edit", ["Search", "Find Album"]),
            ("View", ["Hide Sidebar", "Hide Inspector"]),
            ("Window", ["Mini Player"]),
        ]
        for (menu, items) in table {
            let bar = app.menuBars.menuBarItems[menu]
            XCTAssertTrue(bar.exists, "No \(menu) menu")
            bar.click()
            for item in items {
                XCTAssertTrue(
                    bar.menuItems[item].waitForExistence(timeout: 2), "No “\(item)” in the \(menu) menu")
            }
            app.typeKey(.escape, modifierFlags: [])
        }
    }

    // MARK: Apple's HIG (#201)

    /// File → New Window used to start the app over: the demo closed and both windows went
    /// back to sign-in.
    @MainActor
    func testANewWindowKeepsTheDemoOpen() throws {
        let app = try launch()
        let windows = app.windows.count
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(wait { app.windows.count > windows }, "⌘N opened no window")
        XCTAssertTrue(
            wait { app.descendants(matching: .any).matching(identifier: "shelf").count >= 2 },
            "The new window has no shelf")
        XCTAssertFalse(app.buttons["Try the Demo"].exists, "A new window left the demo")
    }

    /// The system's "B-Sides Help" only said help isn't available; the Help menu keeps its
    /// search until #197 writes the help.
    @MainActor
    func testTheHelpMenuHasNoDeadHelpItem() throws {
        let app = try launch()
        let help = app.menuBars.menuBarItems["Help"]
        XCTAssertTrue(help.exists, "No Help menu")
        help.click()
        XCTAssertFalse(help.menuItems["B-Sides Help"].waitForExistence(timeout: 1), "The dead help item is back")
        app.typeKey(.escape, modifierFlags: [])
    }

    // MARK: Helpers

    /// Launches the demo in a fresh isolated folder, removed after the test.
    @MainActor
    private func launch() throws -> XCUIApplication {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "bsides-ui-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let app = XCUIApplication()
        app.launchArguments = [
            "-BSidesIsolatedData", folder.path(percentEncoded: false),
            "-BSidesLaunch", "demo",
            "-ApplePersistenceIgnoreState", "YES",
            // Shows the middle album as text for `middle(_:)`.
            "-BSidesUITesting", "YES",
            // On the shelf: the view is a setting every isolated run shares, so a test that
            // switched to the list mustn't leave the next one there.
            "-BSidesView", "shelf",
            // Inside the runner's 1024×768 screen, so the inspector is on it too, and no
            // narrower than the window's floor with every pane showing (`MacWindowSize`, #201).
            "-BSidesWindowSize", "1020x680",
        ]
        app.launch()
        XCTAssertTrue(shelf(app).waitForExistence(timeout: 30), "The shelf never showed")
        XCTAssertTrue(
            wait { (try? middle(app)).map { !$0.isEmpty && $0 != "Empty" } ?? false },
            "The demo never loaded: \(app.debugDescription)")
        return app
    }

    @MainActor
    private func shelf(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["shelf"].firstMatch
    }

    @MainActor
    private func albumCard(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["albumCard"].firstMatch
    }

    /// Waits for the album card to show `album` ("title, artist"), by its title.
    @MainActor
    private func waitForCard(_ app: XCUIApplication, toShow album: String) throws {
        let title = String(album.split(separator: ",").first ?? "")
        let element = app.descendants(matching: .any)["albumCard.title"].firstMatch
        XCTAssertTrue(
            wait { element.exists && text(of: element).contains(title) },
            "The album card shows “\(element.exists ? text(of: element) : "nothing")”, not “\(title)”")
    }

    /// Clicks the sidebar's Shelf row, which takes the keyboard focus from the shelf and leaves
    /// the shelf showing.
    @MainActor
    private func focusTheSidebar(_ app: XCUIApplication) throws {
        let row = app.outlines.staticTexts["Shelf"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "No Shelf row in the sidebar")
        row.click()
    }

    /// The middle album, "title, artist", from the text the shelf shows under `-BSidesUITesting`.
    @MainActor
    private func middle(_ app: XCUIApplication) throws -> String {
        let element = app.descendants(matching: .any)["shelf.middle"].firstMatch
        guard element.exists else { throw MiddleUnknown() }
        return text(of: element)
    }

    private struct MiddleUnknown: Error {}

    @MainActor
    @discardableResult
    private func waitForChange(_ app: XCUIApplication, from old: String) throws -> String {
        XCTAssertTrue(wait { (try? middle(app)) != old }, "The shelf stayed on \(old)")
        return try middle(app)
    }

    @MainActor
    private func waitFor(_ app: XCUIApplication, toShow album: String) throws {
        XCTAssertTrue(
            wait { (try? middle(app)) == album },
            "The shelf shows \((try? middle(app)) ?? "nothing"), not \(album)")
    }

    /// Waits until the middle album stops changing for a moment: a roll has landed.
    @MainActor
    private func waitFor(_ app: XCUIApplication, toSettle _: String) throws {
        var last = try middle(app)
        var steady = 0
        XCTAssertTrue(
            wait {
                let now = (try? middle(app)) ?? ""
                steady = now == last ? steady + 1 : 0
                last = now
                return steady >= 10
            }, "The shelf never came to rest")
    }

    /// An element's words: its label and value, and its texts' when it holds some.
    @MainActor
    private func text(of element: XCUIElement) -> String {
        var parts = [element.label, element.value as? String ?? ""]
        for index in 0..<element.staticTexts.count {
            let text = element.staticTexts.element(boundBy: index)
            parts += [text.label, text.value as? String ?? ""]
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Presses ⌘ and `key`, types `text`, and waits for the shelf to roll to an album by it.
    @MainActor
    private func search(_ app: XCUIApplication, with key: String, for text: String) throws {
        app.typeKey(key, modifierFlags: .command)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(
            wait { field.exists && (field.value(forKey: "hasKeyboardFocus") as? Bool ?? false) },
            "⌘\(key.uppercased()) didn't focus the search field")
        app.typeText(text)
        XCTAssertTrue(
            wait { (try? middle(app))?.lowercased().contains(text) ?? false },
            "Searching “\(text)” left the shelf on \((try? middle(app)) ?? "nothing")")
    }

    /// Polls `condition` until it holds or the timeout passes.
    @MainActor
    private func wait(_ condition: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            if condition() { return true }
            RunLoop.current.run(until: .now.addingTimeInterval(0.1))
        }
        return condition()
    }
}
