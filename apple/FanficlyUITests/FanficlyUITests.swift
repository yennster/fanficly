import XCTest
import UIKit

final class FanficlyUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_appLaunches() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.navigationBars["Fanficly"].waitForExistence(timeout: 5))
    }
}

/// Page-by-page layout on whatever device this runs on (CI: an iPhone and an
/// iPad; locally also iPhone Duo or the Mac). The page footer sits on the
/// bottom edge, each page's text runs down to it, and none of that changes
/// when the app is backgrounded, the controls are toggled, a keyboard comes up
/// or the window turns wide enough for two pages. Two bugs this guards
/// against: pages measured for a moment's short layout and left with a band of
/// blank space for good, and the footer riding a keyboard-high inset up the
/// screen. Demo mode with long chapters, so a page mid-chapter is always full.
final class ReaderLayoutTests: XCTestCase {
    private var app: XCUIApplication!

    /// The most blank space a full page may leave under its last line: the
    /// page's bottom margin (12 pt) and a paragraph gap plus a line that
    /// didn't fit (16 + ~27 pt for the
    /// typography these tests set), with slack for text frames. The bugs
    /// left a 130–300 pt band.
    private let maxBlankBelowText: CGFloat = 75

    /// The page's top and bottom margin (ReaderView.pageVerticalMargin): the
    /// page's own frame, which clips its text, ends this far above the footer.
    private let pageMargin: CGFloat = 12

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        var arguments = ["-demoMode", "-demoLongChapters",
                         "-AppleLocale", "en_US", "-AppleLanguages", "(en)", "-app.zoomScale", "1.0"]
        // Starts on Search, except where the test picks sidebar rows: an
        // argument outranks what the app stores, so picking would do nothing.
        if !name.contains("ClosedSidebar") { arguments += ["-app.selectedTabRaw", "search"] }
        // Default typography in page-by-page, whatever this simulator was set to.
        for device in ["phone", "pad", "mac"] {
            arguments += ["-reader.mode.\(device)", "pageByPage",
                          "-reader.fontSizePt.\(device)", "18",
                          "-reader.lineSpacingPt.\(device)", "6",
                          "-reader.paragraphSpacingPt.\(device)", "16"]
        }
        // The keyboard test's way to the New Profile prompt where the Aa menu
        // won't open (see openNewProfilePrompt). Only there: full screen
        // checks no button is left.
        if name.contains("test_keyboard") { arguments.append("-demoNewProfileButton") }
        // Page number in full screen is off by default (full screen drops the
        // footer too); the other full screen tests switch it on to check the
        // footer's room holds the number. The WithoutPageNumber test keeps the
        // default.
        if !name.contains("WithoutPageNumber") {
            for device in ["phone", "pad", "mac"] {
                arguments += ["-reader.fullScreenPageNumber.\(device)", "<true/>"]
            }
        }
        app.launchArguments = arguments
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        #endif
        app.launch()
    }

    override func tearDownWithError() throws {
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        // A test that unfolded iPhone Duo closes it again, so the tests
        // after it run in the pose the simulator booted in.
        if let pose = poseToRestore {
            app.terminate()
            _ = DuoHinge.set(pose)
            sleep(3)
        }
        #endif
    }

    /// The hinge angle to put back after the test (see DuoHinge).
    private var poseToRestore: Double?

    // MARK: - Tests

    func test_pagesFillTheScreen() throws {
        let footer = openReader()
        turnToMiddlePage(footer)
        capture("01-page")
        try assertPageLayout(footer, "on opening")
        #if !targetEnvironment(macCatalyst)
        if UIDevice.current.userInterfaceIdiom == .phone && !isDuoUnfolded {
            // A phone in portrait gives the page the whole width: on iPhone
            // Duo's outer display it runs under the side column of status bar
            // and toolbar strip, as in Apple Books, instead of leaving it blank.
            let window = app.windows.firstMatch.frame
            XCTAssertEqual(footer.frame.minX, window.minX, accuracy: 1, "the page left room on the left")
            XCTAssertEqual(footer.frame.maxX, window.maxX, accuracy: 1, "the page left room on the right")
            // The text doesn't: it keeps a gutter from the screen's edges, and
            // the controls (the Duo's toolbar strip) float over margin only.
            let texts = try storyTextFrames(above: footer.frame)
            let buttons = app.navigationBars.buttons.allElementsBoundByIndex.map { $0.frame }.filter { !$0.isEmpty }
            for text in texts {
                XCTAssertGreaterThanOrEqual(text.minX, window.minX + 15, "text at \(text) touches the left edge")
                XCTAssertLessThanOrEqual(text.maxX, window.maxX - 15, "text at \(text) touches the right edge")
                for button in buttons where button.intersects(text) {
                    XCTFail("the control at \(button) covers text at \(text)")
                }
            }
        }
        #endif
    }

    func test_backgrounding_keepsThePageLayout() throws {
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("The Mac has no home button.")
        #else
        let footer = openReader()
        turnToMiddlePage(footer)
        let before = footer.label
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(footer.waitForExistence(timeout: 8), "the reader came back")
        settle()
        capture("02-after-backgrounding")
        XCTAssertEqual(footer.label, before, "backgrounding moved the page or repaginated")
        try assertPageLayout(footer, "after backgrounding")
        #endif
    }

    func test_togglingTheControls_keepsThePlace() throws {
        let footer = openReader()
        turnToMiddlePage(footer)
        try assertTogglingKeepsThePlace(footer, "one page", screenshots: ("03-full-screen", "04-controls-back"))
    }

    func test_keyboard_leavesTheFooterAndPagesAlone() throws {
        let footer = openReader()
        turnToMiddlePage(footer)
        let before = footer.label
        // The reader's only text field: naming a new settings profile.
        try openNewProfilePrompt()
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 4) else {
            app.alerts.buttons["Cancel"].firstMatch.tap()
            throw XCTSkip("No on-screen keyboard here (a hardware keyboard is connected).")
        }
        capture("05-keyboard-up")
        if footer.exists {
            let window = app.windows.firstMatch.frame
            XCTAssertGreaterThanOrEqual(footer.frame.maxY, window.maxY - 50,
                                        "the footer rode \(window.maxY - footer.frame.maxY) pt up on the keyboard")
        }
        app.alerts.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(waitForAbsence(keyboard), "the keyboard went away")
        settle()
        capture("06-after-keyboard")
        XCTAssertEqual(footer.label, before, "the keyboard repaginated the reader")
        try assertPageLayout(footer, "after the keyboard")
    }

    func test_wideWindow_showsTwoFullPages() throws {
        // A wide window shows a two-page spread: iPad or an iPhone in
        // landscape, iPhone Duo unfolded, the Mac (its window is already wide).
        let footer = openReader()
        turnToMiddlePage(footer)
        #if !targetEnvironment(macCatalyst)
        if !isDuoUnfolded {
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(2)
        }
        #endif
        XCTAssertTrue(footer.waitForExistence(timeout: 8))
        settle()
        if !isDuoUnfolded {
            // Same rule as ReaderSpread.layout: at least 700 pt wide, 1.15× wider
            // than tall, and two pages of at least 280 pt with a 56 pt gutter.
            let bar = footer.frame
            let pageHeight = bar.minY - readerTopEdge(above: bar)
            let expectSpread = bar.width >= 700 && bar.width >= pageHeight * 1.15 && (bar.width - 56) / 2 >= 280
            XCTAssertEqual(page(footer)?.isSpread, expectSpread,
                           "\(bar.width)×\(pageHeight) pt window shows \(footer.label)")
        } else {
            XCTAssertEqual(page(footer)?.isSpread, true, "unfolded iPhone Duo shows \(footer.label)")
        }
        turnToMiddlePage(footer)
        capture("07-wide-window")
        try assertPageLayout(footer, "in a wide window")
        try assertTogglingKeepsThePlace(footer, "in a wide window",
                                            screenshots: ("08-wide-full-screen", "09-wide-controls-back"))
    }

    func test_fullWidthMargins_keepEveryLineOnThePage() throws {
        // 1.12.0: with Page margins at Full (100%), the last line of iPhone
        // Duo's open book was cut off at the bottom of the page in full
        // screen. At 100% a page reaches the side of the reader (the Duo's
        // toolbar strip). One page at full margins, then a wide window.
        app.terminate()
        launchWithFullWidthMargins()
        try assertFullWidthMarginsKeepEveryLineOnThePage(shots: "")
    }

    func test_unfoldedDuo_fullWidthMargins_keepEveryLineOnThePage() throws {
        // The same on iPhone Duo's open book, which is where 1.12.0 cut the
        // line off. Xcode Cloud's Duo boots folded and Device Hub's pose
        // control can't be scripted, so the test unfolds it itself.
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("Not an iPhone Duo.")
        #else
        // Only a foldable reports a hinge angle.
        guard UIDevice.current.userInterfaceIdiom == .phone, let before = DuoHinge.angle() else {
            throw XCTSkip("Not an iPhone Duo (no hinge to read).")
        }
        app.terminate()
        if before < 170 {
            poseToRestore = before  // before the assert, which ends the test if it fails
            XCTAssertTrue(DuoHinge.set(180), "the hinge opened to 180° (it was \(before)°)")
            sleep(3)  // the app moves to the inner display 1–2.5 s after the hinge
        }
        launchWithFullWidthMargins()
        let unfolded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.isDuoUnfolded }, object: nil)
        if XCTWaiter.wait(for: [unfolded], timeout: 20) != .completed {
            capture("16-unfold-failed")
            XCTFail("iPhone Duo didn't unfold: the window is \(app.windows.firstMatch.frame), hinge \(DuoHinge.angle().map { "\($0)°" } ?? "unreadable")")
            return
        }
        try assertFullWidthMarginsKeepEveryLineOnThePage(shots: "unfolded-")
        #endif
    }

    /// Launches with Margins and Page margins at Full (100%).
    private func launchWithFullWidthMargins() {
        for device in ["phone", "pad", "mac"] {
            app.launchArguments += ["-reader.widthPercent.\(device)", "100",
                                    "-reader.spreadWidthPercent.\(device)", "100"]
        }
        app.launch()
    }

    /// Opens the reader (launched at full margins) and checks every line
    /// stays on its page: one page (where the window is narrow), then a wide
    /// window with the controls up and hidden.
    private func assertFullWidthMarginsKeepEveryLineOnThePage(shots: String) throws {
        let footer = openReader()
        turnToMiddlePage(footer)
        capture("\(shots)12-full-margins")
        try assertPageLayout(footer, "full margins")
        #if !targetEnvironment(macCatalyst)
        if !isDuoUnfolded {
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(2)
            XCTAssertTrue(footer.waitForExistence(timeout: 8))
            settle()
            turnToMiddlePage(footer)
        }
        #endif
        capture("\(shots)13-full-margins-wide")
        try assertPageLayout(footer, "full margins in a wide window")
        try assertTogglingKeepsThePlace(footer, "full margins in a wide window",
                                            screenshots: ("\(shots)14-full-margins-full-screen",
                                                          "\(shots)15-full-margins-controls-back"))
    }

    func test_fullScreen_leavesOnlyThePage() throws {
        // As in Apple Books, a tap on the page's middle third hides every
        // control (no back arrow or full screen button stays behind) and
        // another tap brings them all back. Full screen once hid the whole
        // bar and on iPhone Duo the tap back could go nowhere, trapping the
        // reader, so this checks the tap brings the controls back every time.
        let footer = openReader()
        turnToMiddlePage(footer)
        let bar = footer.frame
        let middle = CGPoint(x: bar.midX, y: bar.minY - 200)
        let systemBack = app.buttons["BackButton"]
        let readerItems = readerToolbarItem
        // The work page's own items (WorkDetailView), hidden through
        // ReaderFullScreenKey.
        let hostItems = app.buttons.matching(NSPredicate(
            format: "label IN {'Save to Library', 'Remove from Library'}"))
        let pageNumber = app.descendants(matching: .any).matching(identifier: "reader.pageNumber").firstMatch
        // The split view's sidebar button (iPad, an unfolded iPhone Duo),
        // removed by RootView in full screen.
        let sidebarToggle = app.buttons.matching(NSPredicate(
            format: "identifier == 'ToggleSidebar' OR label IN {'Show Sidebar', 'Hide Sidebar'}"))
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertGreaterThan(sidebarToggle.count, 0, "the sidebar button, with the controls up")
        }
        XCTAssertTrue(systemBack.exists, "the system back button, with the controls up")
        XCTAssertTrue(readerItems.exists, "the reader's toolbar items, with the controls up")
        XCTAssertFalse(pageNumber.exists, "the bare page number only shows in full screen")
        // The middle of the pages as they are now: the page area can shift
        // between rounds (iPhone Duo's strip, a sidebar closing), and a tap
        // left where it was can fall in a turn zone and turn the page instead.
        func pageMiddle() -> CGPoint {
            let pages = pageFrames()
            return pages.isEmpty ? middle
                : CGPoint(x: (pages.map(\.minX).min()! + pages.map(\.maxX).max()!) / 2, y: middle.y)
        }
        for round in 1...2 {
            tap(pageMiddle())
            XCTAssertTrue(waitForAbsence(footer, timeout: 8), "round \(round): the controls hid (\(footer.exists ? footer.label : ""))")
            XCTAssertTrue(waitForAbsence(systemBack, timeout: 8), "round \(round): full screen hides the system back button")
            settle()
            if round == 1 { capture("10-full-screen-only-the-page") }
            XCTAssertFalse(readerItems.exists, "round \(round): full screen hides the reader's items")
            XCTAssertEqual(hostItems.count, 0, "round \(round): full screen hides the work page's items")
            XCTAssertEqual(sidebarToggle.count, 0, "round \(round): full screen hides the sidebar button")
            XCTAssertFalse(app.buttons["reader.fullScreenBack"].exists, "round \(round): no back arrow stays behind")
            XCTAssertTrue(pageNumber.exists, "round \(round): full screen keeps the page number")
            // Where the page is now: closing the sidebar can widen it.
            tap(pageMiddle())
            XCTAssertTrue(footer.waitForExistence(timeout: 8), "round \(round): a tap brought the controls back")
            XCTAssertTrue(systemBack.waitForExistence(timeout: 8), "round \(round): the toolbar came back with its back button")
            XCTAssertTrue(readerItems.waitForExistence(timeout: 8), "round \(round): the toolbar came back with its items")
            XCTAssertTrue(waitForAbsence(pageNumber, timeout: 10), "round \(round): the bare page number went with full screen")
            settle()
        }
        systemBack.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 8), "Back returned to Search")
    }

    func test_fullScreen_keepsAClosedSidebarClosed() throws {
        // An overlay sidebar (an unfolded iPhone Duo held upright) closed
        // with a tap beside it is left collapsed. Full screen then removed
        // the sidebar button, and the split view, left with no way to bring
        // the sidebar back, opened it over the page, every time (#446). Full
        // screen leaves only the page, and the controls coming back don't
        // open it either.
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("The Mac has no sidebar button to remove.")
        #else
        guard UIDevice.current.userInterfaceIdiom == .pad || isDuoUnfolded else {
            throw XCTSkip("No sidebar beside a compact iPhone's reader.")
        }
        let sidebarButton = app.buttons.matching(NSPredicate(
            format: "identifier == 'ToggleSidebar' OR label IN {'Show Sidebar', 'Hide Sidebar'}"))
        // The sidebar's list (the detail has a "Recently Viewed" title too).
        let sidebar = app.collectionViews["Sidebar"]
        // On screen and in front, not just in the tree.
        func sidebarShows() -> Bool {
            let row = sidebar.buttons["Recently Viewed"]
            return row.exists && row.isHittable
                && row.frame.intersection(app.windows.firstMatch.frame).width > 20
        }
        // As in the report: open the sidebar with its button, go to Library
        // and then Recently Viewed, close the sidebar (its button, or a tap
        // on the dimmed detail beside an overlay) and open a work there.
        XCTAssertTrue(sidebarButton.firstMatch.waitForExistence(timeout: 30), "the sidebar button")
        if !sidebarShows() {
            sidebarButton.allElementsBoundByIndex.first { $0.isHittable }?.tap()
            settle()
        }
        XCTAssertTrue(sidebarShows(), "the sidebar opened")
        for row in ["Library", "Recently Viewed"] {
            sidebar.buttons[row].tap()
            settle()
        }
        if sidebarShows() {
            // The unfolded Duo upright shows it as an overlay: a tap beside
            // it closes it, as in the report (closing it with its button
            // didn't bring the bug on). Elsewhere it sits beside the detail
            // and closes with its button. (Not told apart by frames: the
            // detail's rows run under a sidebar beside them too, iPadOS 26's
            // floating sidebar, so they overlap it either way.)
            let window = app.windows.firstMatch.frame
            if isDuoUnfolded && window.height > window.width {
                tap(CGPoint(x: window.maxX - 40, y: window.midY))
            } else {
                sidebarButton.allElementsBoundByIndex.first { $0.isHittable }?.tap()
            }
            settle()
        }
        XCTAssertFalse(sidebarShows(), "the sidebar closed")
        let work = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'The Long Way Home'")).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 10), "Recently Viewed lists the work")
        work.tap()
        let footer = app.descendants(matching: .any).matching(identifier: "reader.pageFooter").firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: 20), "the reader")
        settle()
        turnToMiddlePage(footer)
        let bar = footer.frame
        let middle = CGPoint(x: bar.midX, y: bar.minY - 200)
        XCTAssertFalse(sidebarShows(), "no sidebar beside the reader with the controls up")
        for round in 1...2 {
            tap(middle)
            XCTAssertTrue(waitForAbsence(footer), "round \(round): the controls hid")
            settle()
            if round == 1 { capture("21-full-screen-closed-sidebar") }
            XCTAssertFalse(sidebarShows(), "round \(round): full screen opened the sidebar")
            XCTAssertEqual(sidebarButton.count, 0, "round \(round): full screen hides the sidebar button")
            tap(middle)
            XCTAssertTrue(footer.waitForExistence(timeout: 5), "round \(round): a tap brought the controls back")
            settle()
            XCTAssertFalse(sidebarShows(), "round \(round): the controls came back without the sidebar")
        }
        #endif
    }

    func test_fullScreenWithoutPageNumber_runsToTheBottom() throws {
        // Page number in full screen off (the default): hiding the controls takes the page
        // footer away as well, and the page grows into its room, so the text
        // runs from the top of the screen to the bottom (keeping its place).
        let footer = openReader()
        turnToMiddlePage(footer)
        let bar = footer.frame
        let words = try XCTUnwrap(openingWords(try storyTexts(above: bar)), "text on the page")
        let spread = page(footer)?.isSpread == true
        let pageNumber = app.descendants(matching: .any).matching(identifier: "reader.pageNumber").firstMatch
        let middle = CGPoint(x: bar.midX, y: bar.minY - 200)
        tap(middle)
        XCTAssertTrue(waitForAbsence(footer), "the controls hid")
        settle()
        capture("18-full-screen-no-page-number")
        XCTAssertFalse(pageNumber.exists, "the page number is off")
        // Across the pages on screen now (full screen can close a sidebar and
        // widen them), down to where the footer ended.
        let pages = pageFrames()
        let area = pages.isEmpty ? CGRect(x: bar.minX, y: bar.maxY, width: bar.width, height: 1)
            : CGRect(x: pages.map(\.minX).min()!, y: bar.maxY,
                     width: pages.map(\.maxX).max()! - pages.map(\.minX).min()!, height: 1)
        let widened = area.width > bar.width + 1
        let hidden = try storyTexts(above: area)
        XCTAssertEqual(openingWords(hidden), words, "hiding the controls lost the place")
        // The pages reach into the footer's room: their frames end a page
        // margin above where it ended, not above where it began.
        let pageBottom = pages.map(\.maxY).max() ?? 0
        XCTAssertGreaterThanOrEqual(pageBottom, bar.maxY - pageMargin - 2,
                                    "the page stops \(bar.maxY - pageBottom) pt above the bottom (footer was \(bar))")
        let hiddenSpread = widened
            ? hidden.contains { $0.frame.maxX < area.midX } && hidden.contains { $0.frame.minX > area.midX }
            : spread
        assertPagesFull(hidden, endingAt: bar.maxY, spread: hiddenSpread, across: area, "full screen, no page number")
        try assertTextStaysOnItsPage("full screen, no page number")
        tap(CGPoint(x: area.midX, y: middle.y))
        XCTAssertTrue(footer.waitForExistence(timeout: 5), "the controls came back, with the footer")
        settle()
        capture("19-no-page-number-controls-back")
        XCTAssertEqual(openingWords(try storyTexts(above: footer.frame)), words, "showing the controls lost the place")
        try assertPageLayout(footer, "after full screen without the page number")
    }

    func test_unfoldedDuoWithoutPageNumber_keepsTheTop() throws {
        // iPhone Duo's open book pins its pages' top under the bar
        // (ReaderView.bookTopShift). With Page number in full screen off,
        // hiding the controls also takes the footer away, and the taller page
        // area let go of that pin: 1.14.0 dropped the text far down the screen
        // with a wide blank band above it. The text keeps its top now.
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("Not an iPhone Duo.")
        #else
        guard UIDevice.current.userInterfaceIdiom == .phone, let before = DuoHinge.angle() else {
            throw XCTSkip("Not an iPhone Duo (no hinge to read).")
        }
        app.terminate()
        if before < 170 {
            poseToRestore = before
            XCTAssertTrue(DuoHinge.set(180), "the hinge opened to 180° (it was \(before)°)")
            sleep(3)
        }
        app.launch()
        let unfolded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.isDuoUnfolded }, object: nil)
        if XCTWaiter.wait(for: [unfolded], timeout: 20) != .completed {
            capture("20-unfold-failed")
            XCTFail("iPhone Duo didn't unfold: the window is \(app.windows.firstMatch.frame)")
            return
        }
        let footer = openReader()
        turnToMiddlePage(footer)
        // Only the open book's spread pins its top: one page would pass
        // without checking anything.
        XCTAssertEqual(page(footer)?.isSpread, true, "the unfolded Duo shows a two-page spread (\(footer.label))")
        let bar = footer.frame
        let shown = try storyTexts(above: bar)
        let top = try XCTUnwrap(shown.map(\.frame.minY).min(), "text on the page")
        let words = openingWords(shown)
        tap(CGPoint(x: bar.midX, y: bar.minY - 200))
        XCTAssertTrue(waitForAbsence(footer), "the controls hid")
        settle()
        capture("20-unfolded-full-screen-no-page-number")
        let area = CGRect(x: bar.minX, y: bar.maxY, width: bar.width, height: 1)
        let hidden = try storyTexts(above: area)
        XCTAssertEqual(openingWords(hidden), words, "hiding the controls lost the place")
        let hiddenTop = try XCTUnwrap(hidden.map(\.frame.minY).min(), "text in full screen")
        XCTAssertEqual(hiddenTop, top, accuracy: 2,
                       "full screen moved the text's top from \(top) to \(hiddenTop) pt")
        #endif
    }

    func test_scrollingFullScreen_runsEdgeToEdge() throws {
        // Continuous mode in full screen: the text ran up to the top edge but
        // was cut off above a blank band at the bottom. It now runs to the
        // bottom edge too. A picture for a person to check: XCUITest can't
        // see clipping.
        app.terminate()
        app.launchArguments = app.launchArguments.map { $0 == "pageByPage" ? "continuous" : $0 }
        app.launch()
        let items = openReader(pageByPage: false)
        // Scroll into the story (past the title page's links) so text fills
        // the screen top to bottom, then tap it for full screen, once the text
        // has stopped moving: a tap on a scroll that's still gliding only
        // stops it, leaving the controls up.
        app.swipeUp()
        let window = app.windows.firstMatch.frame
        let screen = CGRect(x: window.minX, y: window.maxY, width: window.width, height: 0)
        try waitForTextToStop(above: screen)
        // A paragraph well clear of the bars, to see whether the text moves.
        let marker = try XCTUnwrap(try storyTexts(above: screen)
            .filter { $0.frame.minY > window.minY + 150 && $0.text.count > 40 }
            .min { $0.frame.minY < $1.frame.minY }, "story text on screen")
        tap(CGPoint(x: window.midX, y: window.midY))
        XCTAssertTrue(waitForAbsence(items, timeout: 8), "full screen")
        try waitForTextToStop(above: screen)
        capture("11-continuous-full-screen")
        let same = try storyTexts(above: screen).first { $0.text == marker.text }
        XCTAssertEqual(same?.frame.minY ?? -1, marker.frame.minY, accuracy: 1, "hiding the controls moved the text")
        tap(CGPoint(x: window.midX, y: window.midY))
        XCTAssertTrue(items.waitForExistence(timeout: 8), "the controls came back")
    }

    func test_fullScreen_evenMarginsInEveryReadingMode() throws {
        // Every reading mode (continuous, swipe by chapter, one page and two
        // pages), in portrait and in landscape: in full screen the text sits
        // in the middle of the screen, its margins even. The unfolded iPhone
        // Duo's text stayed centred beside its toolbar strip once the strip
        // had gone (114 pt from the left edge, 197 pt from the right). Each
        // step saves a picture, controls up and hidden, for a person to check.
        try assertEvenMarginsInEveryReadingMode(shots: "", unfold: false)
    }

    func test_unfoldedDuo_fullScreen_evenMarginsInEveryReadingMode() throws {
        // The same on iPhone Duo's inner display, which is where the margins
        // came out uneven. The test unfolds it itself (see
        // test_unfoldedDuo_fullWidthMargins_keepEveryLineOnThePage).
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("Not an iPhone Duo.")
        #else
        guard UIDevice.current.userInterfaceIdiom == .phone, let before = DuoHinge.angle() else {
            throw XCTSkip("Not an iPhone Duo (no hinge to read).")
        }
        app.terminate()
        if before < 170 {
            poseToRestore = before
            XCTAssertTrue(DuoHinge.set(180), "the hinge opened to 180° (it was \(before)°)")
            sleep(3)
        }
        try assertEvenMarginsInEveryReadingMode(shots: "unfolded-", unfold: true)
        #endif
    }

    /// Launches each reading mode in turn and checks its text is centred in
    /// full screen, in portrait and then landscape (one pose where the device
    /// can't turn: the Mac, and the unfolded Duo, which XCUITest can't turn
    /// upright). `unfold`: wait for iPhone Duo's inner display after each
    /// launch.
    private func assertEvenMarginsInEveryReadingMode(shots: String, unfold: Bool) throws {
        let base = app.launchArguments
        let modes: [(mode: String, spread: Bool, name: String)] = [
            ("continuous", false, "continuous"), ("paginated", false, "swipe-by-chapter"),
            ("pageByPage", false, "one-page"), ("pageByPage", true, "two-pages"),
        ]
        #if targetEnvironment(macCatalyst)
        let orientations = [""]
        #else
        let orientations = unfold ? [""] : ["portrait", "landscape"]
        #endif
        // Where continuous mode's text starts with the controls up, in each
        // pose: swipe by chapter and one page place their text the same way.
        var continuousLeft: [String: CGFloat] = [:]
        for (mode, spread, name) in modes {
            app.terminate()
            #if !targetEnvironment(macCatalyst)
            XCUIDevice.shared.orientation = .portrait
            #endif
            var arguments = base.map { $0 == "pageByPage" ? mode : $0 }
            // The light theme, whatever the simulator's appearance: the
            // top-of-screen check looks for dark text on a light page.
            for device in ["phone", "pad", "mac"] {
                arguments += ["-reader.twoPageSpread.\(device)", spread ? "<true/>" : "<false/>",
                              "-reader.theme.\(device)", "light"]
            }
            app.launchArguments = arguments
            app.launch()
            if unfold {
                let unfolded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.isDuoUnfolded }, object: nil)
                if XCTWaiter.wait(for: [unfolded], timeout: 20) != .completed {
                    capture("\(shots)30-unfold-failed")
                    XCTFail("iPhone Duo didn't unfold: the window is \(app.windows.firstMatch.frame)")
                    return
                }
            }
            _ = openReader(pageByPage: mode == "pageByPage")
            for orientation in orientations {
                #if !targetEnvironment(macCatalyst)
                if orientation == "landscape" {
                    XCUIDevice.shared.orientation = .landscapeLeft
                    sleep(2)
                }
                #endif
                let context = orientation.isEmpty ? name : "\(name) in \(orientation)"
                // Screenshots come out upright only in portrait (and the
                // unfolded Duo's not at all).
                let left = try assertFullScreenCentresTheText(context,
                                                              shot: "\(shots)30-\(name)\(orientation.isEmpty ? "" : "-\(orientation)")",
                                                              pageByPage: mode == "pageByPage",
                                                              checksTop: orientation == "portrait")
                if mode == "continuous" {
                    continuousLeft[orientation] = left
                } else if !spread, let expected = continuousLeft[orientation], let left {
                    // Swipe by chapter drew its text 42 pt to the left beside
                    // the unfolded Duo's strip.
                    XCTAssertEqual(left, expected, accuracy: 2,
                                   "\(context): with the controls up the text starts \(left) pt from the left edge, continuous's \(expected) pt")
                }
            }
        }
    }

    /// Moves into the story (a middle page, or a swipe on), hides the
    /// controls and checks the text's margins from the window's edges are
    /// even, then shows the controls again. Not on the folded iPhone Duo,
    /// whose outer display keeps its text clear of the camera's column on one
    /// side in full screen; its pictures are still saved.
    /// Returns how far the text starts from the window's left edge with the
    /// controls up (nil without story text).
    /// `checksTop`: in the scrolling modes, also check from a screenshot
    /// that full screen's text runs up into the bars' band at the top.
    @discardableResult
    private func assertFullScreenCentresTheText(_ context: String, shot: String, pageByPage: Bool,
                                                checksTop: Bool = false,
                                                file: StaticString = #filePath, line: UInt = #line) throws -> CGFloat? {
        let items = readerToolbarItem
        XCTAssertTrue(items.waitForExistence(timeout: 10), "\(context): the reader's controls", file: file, line: line)
        let window = app.windows.firstMatch.frame
        let screen = CGRect(x: window.minX, y: window.maxY, width: window.width, height: 0)
        if pageByPage {
            let footer = app.descendants(matching: .any).matching(identifier: "reader.pageFooter").firstMatch
            XCTAssertTrue(footer.waitForExistence(timeout: 10), "\(context): the page footer", file: file, line: line)
            settle()
            turnToMiddlePage(footer)
        } else {
            app.swipeUp()
            try waitForTextToStop(above: screen)
        }
        capture("\(shot)-controls")
        // The bottom of the bar across the top (not iPhone Duo's upright
        // strip), the band full screen's text should run up into.
        let barBottom = app.navigationBars.allElementsBoundByIndex.map { $0.frame }
            .filter { $0.width > window.width / 2 && $0.minY < window.midY }
            .map { $0.maxY - window.minY }.max() ?? 0
        // The tap goes to the middle of the text, which is the middle of the
        // reader beside a sidebar too.
        let shown = try storyTexts(above: screen).filter {
            $0.text.count > 80 && $0.frame.maxY > window.minY && $0.frame.minY < window.maxY
        }
        let controlsLeft = shown.map(\.frame.minX).min().map { $0 - window.minX }
        let middle = shown.isEmpty ? window.midX
            : (shown.map(\.frame.minX).min()! + shown.map(\.frame.maxX).max()!) / 2
        tap(CGPoint(x: middle, y: window.midY))
        XCTAssertTrue(waitForAbsence(items, timeout: 8), "\(context): full screen", file: file, line: line)
        if pageByPage { settle() } else { try waitForTextToStop(above: screen) }
        capture("\(shot)-full-screen")
        if checksTop && !pageByPage {
            // Swipe by chapter's text stopped under a blank band where the
            // bar had been (125 pt on an iPhone 18 Pro Max), while continuous
            // scroll's ran to the top. Some text shows in that band, clear of
            // its last few points: the band is several lines tall, so a
            // heading or a paragraph gap can't leave it empty. At least 40 pt
            // where there's no bar across the top.
            let band = max(40, barBottom - 8)
            let top = try XCTUnwrap(firstInkFromTop(app.windows.firstMatch.screenshot(), width: window.width),
                                    "\(context): text in the full screen screenshot", file: file, line: line)
            XCTAssertLessThan(top, band,
                              "\(context): in full screen the text starts \(top) pt below the top of the screen, under the bar's \(barBottom) pt band",
                              file: file, line: line)
        }
        let paragraphs = try storyTexts(above: screen).filter {
            $0.text.count > 80 && $0.frame.maxY > window.minY && $0.frame.minY < window.maxY
        }
        XCTAssertFalse(paragraphs.isEmpty, "\(context): story text on screen in full screen", file: file, line: line)
        if let first = paragraphs.map(\.frame.minX).min(), let last = paragraphs.map(\.frame.maxX).max(),
           !isFoldedDuo {
            let left = first - window.minX, right = window.maxX - last
            // Lines end ragged, so the right margin may run a little wider,
            // never narrower.
            let message = "\(context): in full screen the text is \(left) pt from the left edge and \(right) pt from the right"
            XCTAssertGreaterThanOrEqual(right, left - 2, message, file: file, line: line)
            XCTAssertLessThanOrEqual(right - left, 24, message, file: file, line: line)
        }
        tap(CGPoint(x: window.midX, y: window.midY))
        XCTAssertTrue(items.waitForExistence(timeout: 8), "\(context): the controls came back", file: file, line: line)
        if pageByPage { settle() }
        return controlsLeft
    }

    /// How far below the top of an upright screenshot of the window (`width`
    /// points across) its first dark pixel is, in points, looking across the
    /// middle half of the width (the text, clear of any corner controls).
    /// The reader runs in the light theme here: dark text on a light page
    /// (nil if the top row isn't light, so a dark page can't pass).
    private func firstInkFromTop(_ shot: XCUIScreenshot, width points: CGFloat) -> CGFloat? {
        guard let image = shot.image.cgImage, points > 0 else { return nil }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            // The buffer's first row is the image's top.
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, pixels[0] > 200, pixels[width - 1] > 200 else { return nil }
        let scale = CGFloat(width) / points
        for row in 0..<height {
            let start = row * width
            if pixels[(start + width / 4)..<(start + width * 3 / 4)].contains(where: { $0 < 100 }) {
                return CGFloat(row) / scale
            }
        }
        return nil
    }

    /// iPhone Duo folded: it has a hinge but its window is a phone's.
    private var isFoldedDuo: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        UIDevice.current.userInterfaceIdiom == .phone && !isDuoUnfolded && DuoHinge.angle() != nil
        #endif
    }

    /// Waits until the scrolling modes' text holds still: two looks 0.5 s
    /// apart find the same paragraphs (story-length texts clear of the bars,
    /// as the test's marker is) at the same places.
    private func waitForTextToStop(above bar: CGRect, timeout: TimeInterval = 10) throws {
        let window = app.windows.firstMatch.frame
        func top() throws -> String {
            try storyTexts(above: bar)
                .filter { $0.frame.minY > window.minY + 150 && $0.text.count > 40 }
                .sorted { $0.frame.minY < $1.frame.minY }
                .prefix(3)
                // x too: full screen can move the text sideways (centred
                // once iPhone Duo's strip or an iPad's sidebar has gone).
                .map { "\($0.text.prefix(40))@\(Int($0.frame.minX)),\(Int($0.frame.minY))" }
                .joined(separator: "|")
        }
        var last = try top()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            usleep(500_000)
            let now = try top()
            if now == last { return }
            last = now
        }
    }

    // MARK: - Navigation

    /// Opens a demo work from Search (typing leaves the keyboard up as the
    /// reader opens) and returns the page footer once pages are laid out.
    private func openReader(pageByPage: Bool = true, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let field = app.textFields.firstMatch
        // iPhone launches on the sidebar menu; iPad and the Mac show Search.
        // Right after the simulator boots, the app can take ~30 s to launch
        // and a tap on the menu can go nowhere while it settles, so tap
        // again until Search opens.
        for _ in 0..<3 where !field.waitForExistence(timeout: 5) {
            let row = app.staticTexts["Search"].firstMatch
            if row.waitForExistence(timeout: 4) { row.tap() }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8), "the search field", file: file, line: line)
        field.tap()
        field.typeText("river\n")
        // Results first, with a cheap query: the app is busy as they land,
        // and the label search below walks every element on screen.
        _ = app.cells.firstMatch.waitForExistence(timeout: 20)
        let title = "The Long Way Home"
        let result = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        let cell = result.waitForExistence(timeout: 10) ? result : app.cells.firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "search results", file: file, line: line)
        cell.tap()
        // The scrolling modes have no page footer: the reader's own toolbar
        // items show the reader is open.
        let footer = pageByPage
            ? app.descendants(matching: .any).matching(identifier: "reader.pageFooter").firstMatch
            : readerToolbarItem
        XCTAssertTrue(footer.waitForExistence(timeout: 20), "the reader", file: file, line: line)
        if isDuoUnfolded {
            // Unfolded, the Duo keeps the sidebar beside the reader, which
            // leaves it too narrow for the two-page spread: hide it.
            let hide = app.buttons["Hide Sidebar"].firstMatch
            if hide.exists && hide.isHittable { hide.tap() }
        }
        settle()
        return footer
    }

    /// Turns forward until both edges of what's on screen are full pages in
    /// the middle of a chapter: not its first page (the title page or the
    /// chapter heading) nor its last (which may be short).
    private func turnToMiddlePage(_ footer: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<10 {
            if let page = page(footer), page.first >= 3, page.last < page.total {
                // The label changes as the turn starts: wait for the page to
                // come to rest, or the next tap can land mid-turn and stop it
                // instead of hiding the controls.
                settle()
                return
            }
            let before = footer.label
            let bar = footer.frame
            tap(CGPoint(x: bar.minX + bar.width * 0.9, y: bar.minY - 120))  // the turn-forward third
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label != %@", before), object: footer)], timeout: 3)
        }
        XCTFail("never reached a page mid-chapter: \(footer.label)", file: file, line: line)
    }

    private func openNewProfilePrompt() throws {
        let settings = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'reader_settings_button' OR label == 'Reader settings'")).firstMatch
        if !settings.exists || !settings.isHittable {
            // A narrow nav bar folds trailing items into the system overflow.
            // iPhone Duo's vertical strip has no navigation bar: its overflow
            // is the strip's More button.
            let overflow = app.buttons["BottomOverflowBarButtonItem"].firstMatch
            if overflow.exists && overflow.isHittable {
                overflow.tap()
            } else {
                app.navigationBars.buttons.allElementsBoundByIndex.last?.tap()
            }
        }
        guard settings.waitForExistence(timeout: 4) else { throw XCTSkip("Couldn't find the reader settings menu.") }
        // On Xcode Cloud's folded iPhone Duo (iOS 27.1) XCTest's taps on the
        // reader's strip menus (Aa, Chapters) leave no menu open (a keyboard
        // comes up and closes it, #279), by tap, long press or a tap aimed
        // from the window, while the work's own menu in the same strip opens;
        // by hand Aa's menu opens there, on the simulator and the device. The
        // tap also leaves the app busy for a minute, and an alert asked for
        // then never shows. This test is about the keyboard, so in the strip
        // it opens the prompt with demo mode's stand-in button and leaves Aa
        // alone (drop this once a newer iOS 27.x keeps the menu open under
        // XCUITest; history in #279). The strip stacks the items, so Chapters
        // sits right above Aa.
        let chapters = app.buttons["Chapters"].firstMatch
        if chapters.exists, abs(chapters.frame.midX - settings.frame.midX) < 1,
           chapters.frame.midY < settings.frame.midY {
            let button = app.buttons["reader.newProfileTestButton"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 4), "the reader's New Profile test button")
            tap(CGPoint(x: button.frame.midX, y: button.frame.midY))
            XCTAssertTrue(app.alerts.textFields.firstMatch.waitForExistence(timeout: 8),
                          "the profile name prompt \(menuState())")
            return
        }
        settings.tap()
        capture("05-reader-settings-menu")
        // Any element type: a menu from iPhone Duo's vertical strip may not
        // draw its items as buttons.
        let profile = menuItem(labeled: "Profile")
        XCTAssertTrue(profile.waitForExistence(timeout: 4), "the Profile submenu \(menuState())")
        profile.tap()
        let save = menuItem(labeled: "Save Current as New Profile...")
        XCTAssertTrue(save.waitForExistence(timeout: 4), "Save Current as New Profile…")
        save.tap()
        XCTAssertTrue(app.alerts.textFields.firstMatch.waitForExistence(timeout: 4), "the profile name prompt")
    }

    // MARK: - Layout checks

    /// Hides the controls (full screen) and shows them again. The page keeps
    /// its place: the same first words either way. Hidden, it grows into the
    /// empty bar's room at the top (where there's a bar above it) and still
    /// ends just above the footer's room, which shows only the page number;
    /// shown again, it's full above the footer once more.
    private func assertTogglingKeepsThePlace(_ footer: XCUIElement, _ context: String,
                                             screenshots: (hidden: String, shown: String),
                                             file: StaticString = #filePath, line: UInt = #line) throws {
        let bar = footer.frame
        let shown = try storyTexts(above: bar)
        let words = try XCTUnwrap(openingWords(shown), "\(context): text on the page", file: file, line: line)
        let topBefore = shown.map(\.frame.minY).min() ?? bar.minY
        // A bar across the top of the page, whose room full screen hands over
        // (not iPhone Duo's strip at the side, or its open book, pinned under it).
        let window = app.windows.firstMatch.frame
        let barOnTop = !isDuoUnfolded && readerTopEdge(above: bar) > window.minY + 30
        // Read while the footer is there: full screen takes it out of the tree.
        let spread = page(footer)?.isSpread == true
        let pageNumber = app.descendants(matching: .any).matching(identifier: "reader.pageNumber").firstMatch
        // The middle third of the page shows or hides the controls.
        let middle = CGPoint(x: bar.midX, y: bar.minY - 200)
        tap(middle)
        XCTAssertTrue(waitForAbsence(footer, timeout: 8), "\(context): the controls hid", file: file, line: line)
        settle()
        capture(screenshots.hidden)
        XCTAssertTrue(pageNumber.exists, "\(context): full screen shows the page number", file: file, line: line)
        if pageNumber.exists {
            XCTAssertEqual(pageNumber.frame.midY, bar.midY, accuracy: 2,
                           "\(context): the footer's room changed in full screen", file: file, line: line)
        }
        // Full screen closes a sidebar beside the reader (RootView), so the
        // page can widen into its room, and a page that widens enough becomes
        // a spread: read the text across the pages now on screen, not only
        // where the controls-up footer was.
        let shownPages = pageFrames()
        let area = shownPages.isEmpty ? bar
            : CGRect(x: shownPages.map(\.minX).min()!, y: bar.minY,
                     width: shownPages.map(\.maxX).max()! - shownPages.map(\.minX).min()!, height: bar.height)
        let widened = area.width > bar.width + 1
        let hidden = try storyTexts(above: area)
        let hiddenSpread = widened
            ? hidden.contains { $0.frame.maxX < area.midX } && hidden.contains { $0.frame.minX > area.midX }
            : spread
        XCTAssertEqual(openingWords(hidden), words, "\(context): hiding the controls lost the place",
                       file: file, line: line)
        let topHidden = hidden.map(\.frame.minY).min() ?? bar.minY
        XCTAssertLessThanOrEqual(topHidden, topBefore + 1, "\(context): hiding the controls pushed the text down",
                                 file: file, line: line)
        if barOnTop {
            XCTAssertGreaterThanOrEqual(topBefore - topHidden, 12,
                                        "\(context): the page didn't take the bar's room (text top \(topBefore) → \(topHidden))",
                                        file: file, line: line)
        }
        assertPagesFull(hidden, endingAt: bar.minY, spread: hiddenSpread,
                        across: area, "\(context), full screen", file: file, line: line)
        try assertTextStaysOnItsPage("\(context), full screen", file: file, line: line)
        // The middle of the page as it is now: once widened, the controls-up
        // middle can sit on the right page, where a tap turns it.
        tap(CGPoint(x: area.midX, y: middle.y))
        XCTAssertTrue(footer.waitForExistence(timeout: 8), "\(context): the controls came back", file: file, line: line)
        settle()
        capture(screenshots.shown)
        XCTAssertEqual(openingWords(try storyTexts(above: footer.frame)), words,
                       "\(context): showing the controls lost the place", file: file, line: line)
        try assertPageLayout(footer, "\(context), after toggling the controls", file: file, line: line)
    }

    /// The footer sits on the bottom edge, and each page on screen is full:
    /// its text ends just above the footer, not short of it and not under it.
    private func assertPageLayout(_ footer: XCUIElement, _ context: String,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let window = app.windows.firstMatch.frame
        let bar = footer.frame
        XCTAssertLessThan(bar.height, 60, "\(context): the footer is \(bar.height) pt tall", file: file, line: line)
        XCTAssertGreaterThanOrEqual(bar.maxY, window.maxY - 50,
                                    "\(context): the footer ends \(window.maxY - bar.maxY) pt above the bottom",
                                    file: file, line: line)
        assertPagesFull(try storyTexts(above: bar), endingAt: bar.minY, spread: page(footer)?.isSpread == true,
                        across: bar, "\(context) (\(footer.label))", file: file, line: line)
        try assertTextStaysOnItsPage("\(context) (\(footer.label))", file: file, line: line)
    }

    /// Each page on screen ends just above `edge` (the bottom of the page
    /// area): never past it, and no more than `maxBlankBelowText` short.
    private func assertPagesFull(_ texts: [(frame: CGRect, text: String)], endingAt edge: CGFloat, spread: Bool,
                                 across bar: CGRect, _ context: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let pages = spread ? [(bar.minX, bar.midX), (bar.midX, bar.maxX)] : [(bar.minX, bar.maxX)]
        for (index, (minX, maxX)) in pages.enumerated() {
            let which = pages.count > 1 ? (index == 0 ? "left page" : "right page") : "page"
            let onPage = texts.filter { $0.frame.midX >= minX && $0.frame.midX < maxX }
            guard let bottom = onPage.map(\.frame.maxY).max(), let top = onPage.map(\.frame.minY).min() else {
                // Where the text is instead, for the failure.
                let anywhere = (try? storyTexts(above: CGRect(x: -10_000, y: bar.minY, width: 20_000, height: 1))) ?? []
                let seen = anywhere.prefix(3).map { "\(Int($0.frame.minX))–\(Int($0.frame.maxX))" }
                XCTFail("\(context): no text on the \(which) (\(Int(minX))–\(Int(maxX)) across; text at \(seen); pages \(pageFrames()); "
                        + "paging view \(app.collectionViews.firstMatch.frame); window \(app.windows.firstMatch.frame))",
                        file: file, line: line)
                continue
            }
            // The page clips its text at its own frame, a margin above the edge.
            XCTAssertLessThanOrEqual(bottom, edge - pageMargin + 1,
                                     "\(context): the \(which)'s text runs \(bottom - edge + pageMargin) pt past the page, where it's cut off (text \(top)–\(bottom), pages \(pageFrames()), window \(app.windows.firstMatch.frame))",
                                     file: file, line: line)
            XCTAssertGreaterThanOrEqual(bottom, edge - maxBlankBelowText,
                                        "\(context): \(edge - bottom) pt blank under the \(which)'s text",
                                        file: file, line: line)
        }
    }

    /// The frames of the pages (`reader.page`) on screen, for failure messages.
    private func pageFrames() -> [CGRect] {
        let window = app.windows.firstMatch.frame
        return app.scrollViews.matching(identifier: "reader.page").allElementsBoundByIndex
            .map { $0.frame }.filter { $0.intersection(window).width > $0.width / 2 }
    }

    /// Every line of text on screen lies inside the page that draws it
    /// (`reader.page`, ReaderPageCell's scroll view, which clips it there): a
    /// page holding more than its frame shows cuts its last line off.
    private func assertTextStaysOnItsPage(_ context: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let app: XCUIApplication = self.app
        let window = app.windows.firstMatch.frame
        let found = try MainActor.assumeIsolated {
            var pages: [(page: CGRect, texts: [(frame: CGRect, text: String)])] = []
            func texts(in element: any XCUIElementSnapshot) -> [(frame: CGRect, text: String)] {
                let own: [(frame: CGRect, text: String)] = element.elementType == .staticText && element.frame.height > 0
                    ? [(element.frame, element.label)] : []
                return own + element.children.flatMap(texts)
            }
            func collect(_ element: any XCUIElementSnapshot) {
                // The pages either side of the one showing sit off screen.
                if element.elementType == .scrollView, element.identifier == "reader.page",
                   element.frame.intersection(window).width > element.frame.width / 2 {
                    pages.append((element.frame, texts(in: element)))
                    return
                }
                element.children.forEach(collect)
            }
            collect(try app.snapshot())
            return pages
        }
        XCTAssertFalse(found.isEmpty, "\(context): no page (reader.page) on screen", file: file, line: line)
        for (page, texts) in found {
            // Text the snapshot didn't nest under its page would pass unchecked.
            XCTAssertFalse(texts.isEmpty, "\(context): no text inside the page at \(page)", file: file, line: line)
            for text in texts where text.frame.maxY > page.maxY + 1 || text.frame.minX < page.minX - 1
                || text.frame.maxX > page.maxX + 1 {
                XCTFail("\(context): \"\(text.text.suffix(30))\" at \(text.frame) runs out of its page \(page) and is cut off",
                        file: file, line: line)
                break
            }
        }
    }

    /// Frames of the text across the reader's column(s) above the footer.
    private func storyTextFrames(above bar: CGRect) throws -> [CGRect] {
        try storyTexts(above: bar).map(\.frame)
    }

    /// The text across the reader's column(s) above `bar` (the footer), one
    /// element per paragraph on the page, from one snapshot (querying each
    /// element takes ~0.1 s). The pages either side of the one showing sit off
    /// screen and drop out.
    private func storyTexts(above bar: CGRect) throws -> [(frame: CGRect, text: String)] {
        // The snapshot isn't Sendable, so walk it on the main actor (which UI
        // tests run on) and hand back plain values. Capture only the app: the
        // test case itself can't cross into the main actor.
        let app: XCUIApplication = self.app
        return try MainActor.assumeIsolated {
            var texts: [(frame: CGRect, text: String)] = []
            func collect(_ element: any XCUIElementSnapshot) {
                let frame = element.frame
                if element.elementType == .staticText, frame.height > 0, frame.minY < bar.minY,
                   frame.minX >= bar.minX - 1, frame.maxX <= bar.maxX + 1 {
                    texts.append((frame, element.label))
                }
                element.children.forEach(collect)
            }
            collect(try app.snapshot())
            return texts
        }
    }

    /// The first words on the page (on the left page of a spread).
    private func openingWords(_ texts: [(frame: CGRect, text: String)]) -> String? {
        texts.min { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
            .map { String($0.text.prefix(40)) }
    }

    /// The bottom of the reader's nav bar (the top of its page area).
    private func readerTopEdge(above bar: CGRect) -> CGFloat {
        let bars = app.navigationBars.allElementsBoundByIndex.map { $0.frame }
            .filter { $0.minX <= bar.midX && $0.maxX >= bar.midX && $0.maxY <= bar.minY }
        return bars.map(\.maxY).max() ?? app.windows.firstMatch.frame.minY
    }

    private struct PageNumbers {
        let first: Int, last: Int, total: Int
        var isSpread: Bool { last > first }
    }

    /// "Chapter 1 · Landfall, page 3 of 12" or "…, pages 3–4 of 12".
    private func page(_ footer: XCUIElement) -> PageNumbers? {
        let label = footer.label
        guard let range = label.range(of: #"pages? \d+(–\d+)? of \d+"#, options: .regularExpression) else { return nil }
        let numbers = label[range].split { !$0.isNumber }.compactMap { Int($0) }
        guard let first = numbers.first, let total = numbers.last, numbers.count >= 2 else { return nil }
        return PageNumbers(first: first, last: numbers.count == 3 ? numbers[1] : first, total: total)
    }

    // MARK: - Helpers

    /// The reader's own toolbar item: its Aa menu, or the system overflow
    /// a narrow bar (and iPhone Duo's vertical strip) folds it into.
    private var readerToolbarItem: XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier IN {'reader_settings_button', 'BottomOverflowBarButtonItem'}")).firstMatch
    }

    /// iPhone Duo unfolded: phone idiom, but no other iPhone is 600 pt across.
    private var isDuoUnfolded: Bool {
        let window = app.windows.firstMatch.frame
        return UIDevice.current.userInterfaceIdiom == .phone && min(window.width, window.height) >= 600
    }

    /// Taps a point in the frames' coordinates, measured from the window: the
    /// unfolded Duo reports the app's own frame in portrait while the window
    /// and everything in it are landscape.
    private func tap(_ point: CGPoint) {
        let window = app.windows.firstMatch
        let origin = window.frame.origin
        window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - origin.x, dy: point.y - origin.y)).tap()
    }

    /// A menu's item by the start of its label, whatever element type it draws as.
    private func menuItem(labeled prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ AND elementType IN %@", prefix,
            [XCUIElement.ElementType.button, .menuItem, .cell, .staticText, .other].map(\.rawValue) as NSArray)).firstMatch
    }

    /// What a menu that didn't show its items left on screen, for a failure
    /// message: Xcode Cloud's check shows the message, not the result bundle.
    private func menuState() -> String {
        let focused = app.descendants(matching: .any)
            .matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        let holder = focused.exists ? "\(focused.elementType.rawValue) '\(focused.identifier)' '\(focused.label)'" : "nothing"
        let buttons = app.buttons.allElementsBoundByIndex.prefix(12)
            .map { $0.identifier.isEmpty ? $0.label : "\($0.label)#\($0.identifier)" }
        return "(keyboard up: \(app.keyboards.firstMatch.exists), keyboard focus: \(holder), "
            + "menus: \(app.menus.count), menu items: \(app.menuItems.count), popovers: \(app.popovers.count), "
            + "windows: \(app.windows.count), buttons: \(buttons))"
    }

    private func waitForAbsence(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter.wait(for: [gone], timeout: timeout) == .completed
    }

    /// Saves what's on screen to build/reader-layout-screenshots/<device>/
    /// (CI uploads that folder as the reader-layout-screenshots artifact) and
    /// attaches it to the test result. Taken before a step's checks, so a
    /// failure still leaves a picture of it.
    private func capture(_ name: String) {
        #if targetEnvironment(macCatalyst)
        let shot = app.windows.firstMatch.screenshot()
        #else
        // Unfolded, iPhone Duo's main screen is its dark outer display.
        let shot = isDuoUnfolded ? app.windows.firstMatch.screenshot() : XCUIScreen.main.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let repoRoot = ((#filePath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        let folder = (repoRoot as NSString).appendingPathComponent("build/reader-layout-screenshots/\(device)")
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: (folder as NSString).appendingPathComponent("\(name).png")))
    }

    /// Waits for the reader to come to rest before anything is measured or
    /// tapped: the page-height settle (0.6 s) and the page turn's animation,
    /// then until the page label (the footer's, or full screen's page number)
    /// has held still for a second, so a page turn or a re-pagination still
    /// landing (after a rotation, or the controls hiding or showing) is done.
    /// A fixed pause was too short on a slow simulator: a tap that lands while
    /// a page still moves stops it instead of toggling the controls, and text
    /// read mid-re-pagination isn't the page's. Gives up after `timeout` and
    /// leaves a label that never settles to the checks after it.
    private func settle(timeout: TimeInterval = 12) {
        usleep(800_000)
        let label = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN {'reader.pageFooter', 'reader.pageNumber'}")).firstMatch
        // The label changes as a page turn starts; the pages' frames move
        // until it ends (any page will do: they slide together). One query
        // each, every half second: a busy poll keeps the app answering
        // accessibility queries, which on a slow simulator ends in "Timed
        // out while evaluating UI query".
        let page = app.scrollViews.matching(identifier: "reader.page").firstMatch
        func state() -> String {
            "\(label.exists ? label.label : "-") \(page.exists ? "\(page.frame)" : "-")"
        }
        var last = state()
        var stableSince = Date()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            usleep(500_000)
            let now = state()
            if now != last {
                last = now
                stableSince = Date()
            } else if Date().timeIntervalSince(stableSince) >= 1 {
                return
            }
        }
    }
}

/// Library, Stats, Subscriptions and Settings at the largest accessibility text
/// size (RM-019). Each screen's icon-only buttons must carry a spoken label,
/// and Xcode's accessibility audit runs over what's on screen. Demo mode, so
/// every screen has content without a network or an AO3 login.
final class NonReaderAccessibilityTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        #endif
    }

    func test_library() throws {
        open(tab: "library", title: "Library")
        assertLabeled(["Sort"])
        // The search box is on the screen itself, not a system search bar
        // (the unfolded iPhone Duo folded `.searchable` into a toolbar
        // button; this job runs on iPhone and iPad, so it checks the box is
        // there and takes typing, not the Duo itself).
        // Any element type: with the search-field trait XCUITest can report
        // it as a SearchField or a TextField.
        let search = app.descendants(matching: .any)["library.search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the Library's search box")
        XCTAssertTrue(search.isHittable, "the Library's search box is on screen")
        audit("library")
        search.tap()
        search.typeText("Signal")
        XCTAssertEqual(search.value as? String, "Signal", "the search box takes typing")
    }

    func test_stats() throws {
        open(tab: "stats", title: "Stats")
        assertLabeled(["Share"])
        audit("stats")
        // The ‹ › period buttons only show for a dated period. At this text
        // size the period picker is a menu (segments clip their titles).
        let week = app.buttons["Week"].firstMatch
        if !week.waitForExistence(timeout: 2) {
            let menu = app.buttons.matching(NSPredicate(
                format: "label == 'Period' OR label CONTAINS 'All Time'")).firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 3), "the period menu")
            menu.tap()
        }
        if week.waitForExistence(timeout: 3) { week.tap() }
        assertLabeled(["Previous week", "Next week"])
        audit("stats-week")
    }

    func test_subscriptions() throws {
        open(tab: "subscriptions", title: "Subscriptions")
        // Demo mode starts with none stored; Refresh fetches the demo list.
        let empty = app.buttons["Refresh"].firstMatch
        if empty.waitForExistence(timeout: 3) { empty.tap() }
        usleep(2_000_000)
        assertLabeled(["Refresh subscriptions"])
        audit("subscriptions")
    }

    func test_settings() throws {
        open(tab: "settings", title: "Settings")
        audit("settings")
        for page in 1...4 {
            app.swipeUp()
            app.waitForScrollToStop()
            audit("settings-\(page)")
        }
    }

    /// Settings → Theme & typography, from a fresh launch: its row is near
    /// the top of Settings, so the test no longer has to find its way back
    /// up the list after the audits above swiped down it (where it once
    /// gave up, or tapped the row while the list still moved).
    func test_readerSettings() throws {
        open(tab: "settings", title: "Settings")
        let reader = app.buttons["Theme & typography"].firstMatch
        guard app.scrollUntilOnScreen(reader) else {
            XCTFail("Theme & typography row")
            return
        }
        reader.tap()
        // Reader settings loads the voice list off the main thread, which
        // can take a while on a cold simulator.
        XCTAssertTrue(app.navigationBars["Reader"].waitForExistence(timeout: 15), "Theme & typography opened")
        app.waitForScrollToStop()
        audit("reader-settings")
        // The text-size row's −/+ buttons are icon-only.
        let increase = app.buttons["Increase Text size"].firstMatch
        XCTAssertTrue(app.scrollUntilOnScreen(increase, maxSwipes: 12), "the text size row")
        assertLabeled(["Decrease Text size", "Increase Text size"])
        audit("reader-settings-sliders")
    }

    // MARK: - Helpers

    /// Launches at the largest accessibility text size on `tab`. iPhone
    /// launches on the sidebar menu, so tap the row there when the tab isn't
    /// already showing.
    private func open(tab: String, title: String, file: StaticString = #filePath, line: UInt = #line) {
        app.launchArguments = ["-demoMode",
                               "-AppleLocale", "en_US", "-AppleLanguages", "(en)",
                               "-app.selectedTabRaw", tab, "-app.zoomScale", "1.0",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let bar = app.navigationBars[title]
        if !bar.waitForExistence(timeout: 8) {
            let row = app.staticTexts[title].firstMatch
            if app.scrollUntilOnScreen(row) { row.tap() }
        }
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "the \(title) screen", file: file, line: line)
        app.waitForScrollToStop()
    }

    /// Every one of these buttons is on screen, found by its spoken label.
    private func assertLabeled(_ labels: [String], file: StaticString = #filePath, line: UInt = #line) {
        for label in labels {
            XCTAssertTrue(app.buttons[label].firstMatch.waitForExistence(timeout: 5),
                          "a button labeled \"\(label)\"", file: file, line: line)
        }
    }

    /// Runs Xcode's accessibility audit and logs every issue it finds, with a
    /// screenshot of the screen it ran on.
    private func audit(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "a11y-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
        do {
            try app.performAccessibilityAudit { issue in
                let element = issue.element
                print("A11Y-AUDIT [\(name)] type=\(issue.auditType.rawValue) \(issue.compactDescription) | label=\"\(element?.label ?? "")\" id=\"\(element?.identifier ?? "")\" kind=\(element?.elementType.rawValue ?? 0) frame=\(element?.frame ?? .zero) | \(issue.detailedDescription)")
                return true
            }
        } catch {
            print("A11Y-AUDIT [\(name)] audit failed: \(error)")
        }
    }
}

#if !targetEnvironment(macCatalyst)
/// Opens and closes iPhone Duo's hinge in the simulator from a UI test. Xcode
/// has no API for it (XCUIDevice and simctl have no pose; Device Hub's control
/// can't be scripted), so this sends the vendor-defined HID event Device Hub's
/// hinge slider sends, through the simulator's private IOHIDEventSystem, and
/// reads the angle back from CoreMotion's private CMAngleManager, which UIKit's
/// UIHinge reads. The protocol is the one artemnovichkov/hinge (MIT) found,
/// verified with Xcode 27.1 and 27.2 on the iOS 27.1 runtime. A later Xcode
/// may change it: then the test skips (no angle to read) or fails saying the
/// Duo didn't unfold.
enum DuoHinge {
    private typealias CreateVendorEvent = @convention(c) (CFAllocator?, UInt64, UInt32, UInt32, UInt32,
                                                          UnsafePointer<UInt8>?, CFIndex, UInt32) -> OpaquePointer?
    private typealias CreateClient = @convention(c) (CFAllocator?, Int32, CFDictionary?) -> OpaquePointer?
    private typealias Dispatch = @convention(c) (OpaquePointer, OpaquePointer) -> Void
    private typealias Serialize = @convention(c) (CFTypeRef, CFOptionFlags) -> Unmanaged<CFData>?

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let pointer = dlsym(iokit, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    /// Sends the hinge to `degrees` (0 closed, 180 flat) and waits up to
    /// `timeout` for CoreMotion to report it.
    static func set(_ degrees: Double, timeout: TimeInterval = 5) -> Bool {
        guard let createEvent = symbol("IOHIDEventCreateVendorDefinedEvent", as: CreateVendorEvent.self),
              let createClient = symbol("IOHIDEventSystemClientCreateWithType", as: CreateClient.self),
              let dispatch = symbol("IOHIDEventSystemClientDispatchEvent", as: Dispatch.self),
              let serialize = symbol("IOCFSerialize", as: Serialize.self),
              let client = createClient(nil, 4, nil) else { return false }  // 4: a simple client
        let target = min(180, max(0, degrees))
        let payload: NSDictionary = ["provider": "com.apple.Virtualization.VirtualMachines",
                                     "source": "hinge-slider-control", "type": "range", "value": target]
        guard let data = serialize(payload, 1)?.takeRetainedValue() else { return false }  // 1: binary
        let length = CFDataGetLength(data)
        guard let event = createEvent(nil, mach_absolute_time(), 0xFF61, 0x5B, 0,
                                      CFDataGetBytePtr(data), length, 0) else { return false }
        dispatch(client, event)
        Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(event)).release()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let angle = angle(), abs(angle - target) <= 0.5 { return true }
            usleep(200_000)
        }
        return false
    }

    /// The hinge angle in degrees, or nil when this simulator reports none.
    static func angle() -> Double? {
        let isAvailable = NSSelectorFromString("isAvailable")
        typealias Flag = @convention(c) (AnyClass, Selector) -> Bool
        guard dlopen("/System/Library/Frameworks/CoreMotion.framework/CoreMotion", RTLD_NOW) != nil,
              let managerClass = NSClassFromString("CMAngleManager") as? NSObject.Type,
              managerClass.responds(to: isAvailable),
              unsafeBitCast(managerClass.method(for: isAvailable), to: Flag.self)(managerClass, isAvailable)
        else { return nil }
        let manager = managerClass.init()
        let start = NSSelectorFromString("startAngleUpdatesToQueue:handler:")
        guard manager.responds(to: start) else { return nil }
        let reading = AngleReading()
        let handler: @convention(block) (NSObject) -> Void = { angle in
            let value = (angle.value(forKey: "angleDegrees") as? NSNumber)?.doubleValue
            reading.store(value)
        }
        typealias StartUpdates = @convention(c) (NSObject, Selector, OperationQueue, AnyObject) -> Void
        let startUpdates = unsafeBitCast(manager.method(for: start), to: StartUpdates.self)
        startUpdates(manager, start, OperationQueue(), handler as AnyObject)
        defer { _ = manager.perform(NSSelectorFromString("stopAngleUpdates")) }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            if let value = reading.value { return value }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return nil
    }

    /// The latest angle, written from CoreMotion's queue.
    private final class AngleReading: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Double?
        var value: Double? { lock.withLock { stored } }
        func store(_ value: Double?) { lock.withLock { if let value { stored = value } } }
    }
}
#endif

/// Pictures of What's New (#422) for review: the Settings row and the history
/// it opens (the app doesn't pop it up after an update). Saved beside the
/// reader layout pictures, so CI uploads them in the same artifact.
final class WhatsNewScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        #endif
    }

    func test_whatsNew_settingsRowAndHistory() throws {
        app.launchArguments = ["-demoMode",
                               "-AppleLocale", "en_US", "-AppleLanguages", "(en)",
                               "-app.selectedTabRaw", "settings", "-app.zoomScale", "1.0"]
        app.launch()
        if !app.navigationBars["Settings"].waitForExistence(timeout: 8) {
            let row = app.staticTexts["Settings"].firstMatch
            if app.scrollUntilOnScreen(row) { row.tap() }
        }
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10), "Settings")
        let whatsNew = app.buttons["What's New"].firstMatch
        let found = app.scrollUntilOnScreen(whatsNew, maxSwipes: 16)
        capture("whats-new-1-settings-row")
        XCTAssertTrue(found, "Settings → About → What's New")
        guard found else { return }

        whatsNew.tap()
        XCTAssertTrue(app.navigationBars["What's New"].waitForExistence(timeout: 5), "the history")
        usleep(800_000)
        capture("whats-new-2-history")
        app.swipeUp()
        usleep(800_000)
        capture("whats-new-3-history-older")
    }

    private func capture(_ name: String) {
        #if targetEnvironment(macCatalyst)
        let shot = app.windows.firstMatch.screenshot()
        #else
        let shot = XCUIScreen.main.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let repoRoot = ((#filePath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        let folder = (repoRoot as NSString).appendingPathComponent("build/reader-layout-screenshots/\(device)")
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: (folder as NSString).appendingPathComponent("\(name).png")))
    }
}

/// The Library's + menu adds EPUBs, and its Fanficly Cloud line shows whether
/// the library syncs and opens Fanficly Cloud. Saved beside the reader layout
/// pictures for review.
final class LibraryCloudStatusTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        #endif
    }

    func test_cloudStatus_opensFanficlyCloud() throws {
        app.launchArguments = ["-demoMode",
                               "-AppleLocale", "en_US", "-AppleLanguages", "(en)",
                               "-app.selectedTabRaw", "library", "-app.zoomScale", "1.0", "-demoCloudStatus"]
        app.launch()
        if !app.navigationBars["Library"].waitForExistence(timeout: 8) {
            let row = app.staticTexts["Library"].firstMatch
            if app.scrollUntilOnScreen(row) { row.tap() }
        }
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 10), "Library")
        let status = app.buttons["library.cloudStatus"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5), "the Fanficly Cloud line")
        usleep(800_000)
        capture("library-cloud-1-status")
        XCTAssertTrue(status.label.contains("Fanficly Cloud"), status.label)
        let add = app.buttons["library.addEPUBs"].firstMatch
        XCTAssertTrue(add.exists, "the + button")
        XCTAssertEqual(add.label, "Add EPUBs")
        if add.exists {
            add.tap()
            XCTAssertTrue(app.buttons["Add EPUB Files…"].waitForExistence(timeout: 5), "the + menu")
            usleep(600_000)
            capture("library-cloud-2-add-menu")
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92)).tap()
            usleep(600_000)
        }
        guard status.exists else { return }

        status.tap()
        XCTAssertTrue(app.navigationBars["Fanficly Cloud"].waitForExistence(timeout: 5), "Fanficly Cloud")
        usleep(800_000)
        capture("library-cloud-3-sign-in")
    }

    private func capture(_ name: String) {
        #if targetEnvironment(macCatalyst)
        let shot = app.windows.firstMatch.screenshot()
        #else
        let shot = XCUIScreen.main.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let repoRoot = ((#filePath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        let folder = (repoRoot as NSString).appendingPathComponent("build/reader-layout-screenshots/\(device)")
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: (folder as NSString).appendingPathComponent("\(name).png")))
    }
}

/// More than one window (RM-041): File → New Window (⌘N) on the iPad opens a
/// second window without upsetting the first, and on the tab last picked.
/// A smoke test and pictures for review: a full-screen window looks the same
/// whichever window it is. Saved beside the reader layout pictures, so CI
/// uploads them too.
final class MultipleWindowsScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    func test_newWindow_opensBesideTheFirst() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("A second window needs an iPad here (or an unfolded iPhone Duo, or the Mac).")
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments = ["-demoMode",
                               "-AppleLocale", "en_US", "-AppleLanguages", "(en)",
                               "-app.selectedTabRaw", "library", "-app.zoomScale", "1.0"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 10), "Library")
        usleep(800_000)
        capture("windows-1-first-window")

        app.typeKey("n", modifierFlags: .command)
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "the second window came up without a crash")
        capture("windows-2-new-window")

        let search = app.staticTexts["Search"].firstMatch
        if search.waitForExistence(timeout: 5), search.isHittable {
            search.tap()
            usleep(800_000)
            capture("windows-3-new-window-on-search")
        }
        XCTAssertEqual(app.state, .runningForeground)

        // File → Close Window: the next tests relaunch with one window, not
        // a restored second one.
        app.typeKey("w", modifierFlags: .command)
        sleep(1)
        XCUIDevice.shared.orientation = .portrait
    }

    private func capture(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let repoRoot = ((#filePath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        let folder = (repoRoot as NSString).appendingPathComponent("build/reader-layout-screenshots/\(device)")
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: (folder as NSString).appendingPathComponent("\(name).png")))
    }
}

/// The Cloud+ unlock sheet in demo mode's locked state (`-cloudPlusLocked`,
/// with demo mode's stand-in plans): it opens from Settings → App Color &
/// Icon, shows what App Review asks for, switches plans, and closes.
final class CloudPlusUnlockTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        #endif
    }

    func test_unlockSheet_opensFromAppColorAndIcon() throws {
        app.launchArguments = ["-demoMode", "-cloudPlusLocked",
                               "-AppleLocale", "en_US", "-AppleLanguages", "(en)",
                               "-app.selectedTabRaw", "settings", "-app.zoomScale", "1.0"]
        app.launch()
        if !app.navigationBars["Settings"].waitForExistence(timeout: 8) {
            let row = app.staticTexts["Settings"].firstMatch
            if app.scrollUntilOnScreen(row) { row.tap() }
        }
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10), "Settings")
        let appearance = app.staticTexts["App Color & Icon"].firstMatch
        XCTAssertTrue(app.scrollUntilOnScreen(appearance), "Settings → App Color & Icon")
        appearance.tap()

        let open = app.buttons["cloudPlus.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 8), "the Get Fanficly Cloud+ row")
        capture("cloudplus-1-settings-row")
        open.tap()

        XCTAssertTrue(app.staticTexts["Make Fanficly yours."].waitForExistence(timeout: 8), "the unlock sheet")
        usleep(800_000)
        capture("cloudplus-2-sheet")

        let buy = app.buttons["cloudPlus.buy"].firstMatch
        XCTAssertTrue(app.scrollUntilOnScreen(buy), "Get Cloud+")
        XCTAssertTrue(buy.label.contains("$34.99"), "yearly is picked first: \(buy.label)")
        XCTAssertTrue(app.scrollUntilOnScreen(app.buttons["Restore Purchases"].firstMatch), "Restore Purchases")
        for (id, name) in [("cloudPlus.terms", "Terms of Use"), ("cloudPlus.privacy", "Privacy Policy")] {
            XCTAssertTrue(app.scrollUntilOnScreen(app.descendants(matching: .any)[id].firstMatch), name)
        }
        XCTAssertTrue(app.staticTexts["Fanficly Cloud+"].firstMatch.exists, "the subscription's name")
        capture("cloudplus-3-sheet-plans")

        let monthly = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Monthly")).firstMatch
        XCTAssertTrue(monthly.exists, "the Monthly plan")
        monthly.tap()
        let deadline = Date().addingTimeInterval(5)
        while !buy.label.contains("$3.99"), Date() < deadline { usleep(200_000) }
        XCTAssertTrue(buy.label.contains("$3.99"), "Monthly picked: \(buy.label)")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "renews every month")).firstMatch.exists,
                      "the monthly renewal terms")
        capture("cloudplus-4-sheet-monthly")

        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5), "closing returns to App Color & Icon")
    }

    private func capture(_ name: String) {
        #if targetEnvironment(macCatalyst)
        let shot = app.windows.firstMatch.screenshot()
        #else
        let shot = XCUIScreen.main.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let repoRoot = ((#filePath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        let folder = (repoRoot as NSString).appendingPathComponent("build/reader-layout-screenshots/\(device)")
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: (folder as NSString).appendingPathComponent("\(name).png")))
    }
}

/// Settings → About → Get Help: the two places a report goes, at the default
/// text size and the largest one. The
/// pictures go with the reader layout ones (CI's artifact).
final class GetHelpScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        #endif
    }

    func test_getHelp_showsBothDestinations() throws {
        try openGetHelp(extraArguments: [], prefix: "get-help")
    }

    func test_getHelp_atTheLargestTextSize() throws {
        try openGetHelp(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
                        prefix: "get-help-xxxl")
    }

    private func openGetHelp(extraArguments: [String], prefix: String) throws {
        app.launchArguments = ["-demoMode",
                               "-AppleLocale", "en_US", "-AppleLanguages", "(en)",
                               "-app.selectedTabRaw", "settings", "-app.zoomScale", "1.0"] + extraArguments
        app.launch()
        if !app.navigationBars["Settings"].waitForExistence(timeout: 8) {
            let row = app.staticTexts["Settings"].firstMatch
            if app.scrollUntilOnScreen(row) { row.tap() }
        }
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10), "Settings")
        let row = app.buttons["settings.support"].firstMatch
        let found = app.scrollUntilOnScreen(row, maxSwipes: 20)
        capture("\(prefix)-1-settings-row")
        XCTAssertTrue(found, "Settings → About → Get Help")
        guard found else { return }
        row.tap()
        XCTAssertTrue(app.navigationBars["Get Help"].waitForExistence(timeout: 5), "Get Help")
        XCTAssertTrue(app.buttons["support.discussion"].firstMatch.waitForExistence(timeout: 5), "GitHub Discussions")
        usleep(800_000)
        capture("\(prefix)-2-screen")
        XCTAssertTrue(app.scrollUntilOnScreen(app.buttons["support.email"].firstMatch, maxSwipes: 12), "Email the developer")
    }

    private func capture(_ name: String) {
        #if targetEnvironment(macCatalyst)
        let shot = app.windows.firstMatch.screenshot()
        #else
        let shot = XCUIScreen.main.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let repoRoot = ((#filePath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        let folder = (repoRoot as NSString).appendingPathComponent("build/reader-layout-screenshots/\(device)")
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: (folder as NSString).appendingPathComponent("\(name).png")))
    }
}

extension XCUIApplication {
    /// Whether `element` is on screen and a tap lands on it. Its frame
    /// first: asking `isHittable` of a list row scrolled off screen fails the
    /// test outright ("Failed to determine hittability … Activation point
    /// invalid"); once its middle is inside the window, `isHittable` answers
    /// (false under a bar).
    func isOnScreen(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        let window = windows.firstMatch.frame
        guard !frame.isEmpty, !window.isEmpty,
              window.insetBy(dx: 0, dy: 20).contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
        return element.isHittable
    }

    /// Swipes the screen until `element` is on screen (`upward` swipes move
    /// down the list), looking after each swipe once the list has stopped
    /// moving and its new rows have had time to appear, instead of counting
    /// swipes and looking once. Returns whether it got there.
    @discardableResult
    func scrollUntilOnScreen(_ element: XCUIElement, upward: Bool = true, maxSwipes: Int = 10) -> Bool {
        if element.waitForExistence(timeout: 2), isOnScreen(element) { return true }
        for _ in 0..<maxSwipes {
            // Slow swipes: a fling can carry the row past the screen.
            if upward { swipeUp(velocity: .slow) } else { swipeDown(velocity: .slow) }
            waitForScrollToStop()
            guard element.waitForExistence(timeout: 2) else { continue }
            if isOnScreen(element) { return true }
            // Gone past it (under the bar at the far edge): one swipe back.
            let window = windows.firstMatch.frame
            let midY = element.frame.midY
            if upward ? midY < window.midY : midY > window.midY {
                if upward { swipeDown(velocity: .slow) } else { swipeUp(velocity: .slow) }
                waitForScrollToStop()
                return isOnScreen(element)
            }
        }
        return false
    }

    /// Waits for a swiped list to stop gliding: XCUITest only waits for the
    /// app to go idle, which a deceleration doesn't hold up. Two looks 0.4 s
    /// apart find the first cell (or text) at the same place, or 5 s pass.
    func waitForScrollToStop(timeout: TimeInterval = 5) {
        let marker = cells.count > 0 ? cells.firstMatch : staticTexts.firstMatch
        var last = marker.exists ? marker.frame : .null
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            usleep(400_000)
            let now = marker.exists ? marker.frame : .null
            if now == last { return }
            last = now
        }
    }
}
