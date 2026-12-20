import XCTest
import SwiftUI
@testable import Fanficly

/// The reading column: phone settings cap line length on wide layouts (a Pro
/// Max in landscape, iPhone Duo unfolded); iPad and Mac keep the plain
/// percentage the user chose.
final class ReaderMetricsTests: XCTestCase {
    func test_narrowPhone_usesThePercentage() {
        let w = ReaderMetrics.textColumnWidth(containerWidth: 402, widthPercent: 90, fontSize: 18, limitLineLength: true)
        XCTAssertEqual(w, 361, "402 × 90%, in whole points")
    }

    func test_widePhoneLayout_capsAtAbout80Characters() {
        let w = ReaderMetrics.textColumnWidth(containerWidth: 951, widthPercent: 90, fontSize: 18, limitLineLength: true)
        XCTAssertEqual(w, 18 * ReaderMetrics.maxLineLengthEm)
    }

    func test_capScalesWithTextSize() {
        let big = ReaderMetrics.textColumnWidth(containerWidth: 951, widthPercent: 100, fontSize: 24, limitLineLength: true)
        XCTAssertEqual(big, min(951 - 2 * ReaderMetrics.minimumGutter, 24 * ReaderMetrics.maxLineLengthEm))
    }

    func test_fullMargins_keepAGutter() {
        let w = ReaderMetrics.textColumnWidth(containerWidth: 402, widthPercent: 100, fontSize: 18, limitLineLength: true)
        XCTAssertEqual(w, 402 - 2 * ReaderMetrics.minimumGutter)
    }

    /// iPhone Duo's outer display: 466 pt wide, its side column 84 pt in
    /// the scrolling modes.
    func test_duoColumn_marginsShareTheRoomBesideIt() {
        let p = ReaderMetrics.textColumnPlacement(containerWidth: 466, widthPercent: 70, fontSize: 18,
                                                  limitLineLength: true, reservedTrailing: 84)
        XCTAssertEqual(p.width, 267, "70% of the 382 pt beside the column")
        XCTAssertEqual(p.leading, 57.5, "centred beside the column")
        XCTAssertLessThanOrEqual(p.leading + p.width, 466 - 84 - ReaderMetrics.minimumGutter)
    }

    func test_duoColumn_everyMarginsSettingChangesTheText() {
        let widths = [60.0, 70, 80, 90, 100].map {
            ReaderMetrics.textColumnPlacement(containerWidth: 466, widthPercent: $0, fontSize: 18,
                                              limitLineLength: true, reservedTrailing: 84).width
        }
        XCTAssertEqual(Set(widths).count, widths.count, "\(widths)")
    }

    func test_duoColumn_fullMarginsKeepTheGutter() {
        for (leading, trailing) in [(CGFloat(0), CGFloat(84)), (84, 0)] {
            let p = ReaderMetrics.textColumnPlacement(containerWidth: 466, widthPercent: 100, fontSize: 18,
                                                      limitLineLength: true, reservedLeading: leading,
                                                      reservedTrailing: trailing)
            XCTAssertEqual(p.width, 466 - 84 - 2 * ReaderMetrics.minimumGutter)
            XCTAssertEqual(p.leading, leading + ReaderMetrics.minimumGutter)
        }
    }

    /// The unfolded iPhone Duo in landscape, 951 pt wide with its 84 pt strip
    /// on the right, at a 16 pt text size (the 40 em cap, 640 pt): with the
    /// controls up the text is centred beside the strip; in full screen,
    /// where the strip is gone (though the window still reports its column),
    /// it keeps its width and sits in the middle of the screen, still clear
    /// of the column. Left beside the strip, it sat 114 pt from the left edge
    /// and 197 pt from the right.
    func test_duoFullScreen_centresACappedColumnOnTheWholeScreen() {
        for fontSize in [16.0, 18] {
            let up = ReaderMetrics.textColumnPlacement(containerWidth: 951, widthPercent: 90, fontSize: fontSize,
                                                       limitLineLength: true, reservedTrailing: 84)
            XCTAssertEqual(up.width, CGFloat(fontSize * ReaderMetrics.maxLineLengthEm))
            XCTAssertEqual(up.leading, (867 - up.width) / 2, "centred beside the strip")
            let hidden = ReaderMetrics.centredPlacement(width: up.width, containerWidth: 951, reservedTrailing: 84)
            XCTAssertEqual(hidden.width, up.width, "the same width, so nothing reflows")
            XCTAssertEqual(hidden.leading, 951 - hidden.leading - hidden.width, "even margins at \(fontSize) pt")
            XCTAssertLessThanOrEqual(hidden.leading + hidden.width, 951 - 84 - ReaderMetrics.minimumGutter,
                                     "clear of the column")
        }
    }

    /// Text too wide to sit in the middle clear of the column goes as near
    /// it as it can: the folded Duo's outer display (466 pt, the camera's
    /// 84 pt column) at 70%.
    func test_duoFullScreen_movesAsNearTheMiddleAsTheColumnAllows() {
        let up = ReaderMetrics.textColumnPlacement(containerWidth: 466, widthPercent: 70, fontSize: 18,
                                                   limitLineLength: true, reservedTrailing: 84)
        XCTAssertEqual(up.leading, 57.5)
        let hidden = ReaderMetrics.centredPlacement(width: up.width, containerWidth: 466, reservedTrailing: 84)
        XCTAssertEqual(hidden.width, up.width)
        XCTAssertEqual(hidden.leading, 466 - 84 - ReaderMetrics.minimumGutter - up.width, "the column's gutter")
        // At Full the text already fills the room beside the column.
        let full = ReaderMetrics.textColumnPlacement(containerWidth: 466, widthPercent: 100, fontSize: 18,
                                                     limitLineLength: true, reservedTrailing: 84)
        XCTAssertEqual(ReaderMetrics.centredPlacement(width: full.width, containerWidth: 466, reservedTrailing: 84).leading,
                       full.leading)
        // A column on the left keeps the text clear of it the same way.
        let left = ReaderMetrics.centredPlacement(width: up.width, containerWidth: 466, reservedLeading: 84)
        XCTAssertEqual(left.leading, 84 + ReaderMetrics.minimumGutter)
    }

    /// However wide the text, centring keeps the minimum gutter.
    func test_centredPlacement_keepsTheGutter() {
        let p = ReaderMetrics.centredPlacement(width: 940, containerWidth: 951)
        XCTAssertEqual(p.leading, ReaderMetrics.minimumGutter)
    }

    func test_noColumn_centres() {
        let p = ReaderMetrics.textColumnPlacement(containerWidth: 402, widthPercent: 90, fontSize: 18,
                                                  limitLineLength: true)
        XCTAssertEqual(p.width, 361)
        XCTAssertEqual(p.leading, 20.5)
    }

    /// A page of the unfolded iPhone Duo's spread, 447 pt wide: at Full the
    /// text keeps the minimum gutter on its outer side only and runs up to
    /// the spread's gutter, which is blank room already.
    func test_spreadPage_fullMarginsRunToTheGutter() {
        let left = ReaderMetrics.textColumnPlacement(containerWidth: 447, widthPercent: 100, fontSize: 18,
                                                     limitLineLength: true, gutterSide: .trailing)
        let right = ReaderMetrics.textColumnPlacement(containerWidth: 447, widthPercent: 100, fontSize: 18,
                                                      limitLineLength: true, gutterSide: .leading)
        XCTAssertEqual(left.width, 447 - ReaderMetrics.minimumGutter)
        XCTAssertEqual(right.width, left.width, "both pages paginate at one width")
        XCTAssertEqual(left.leading, ReaderMetrics.minimumGutter, "the outer side keeps its gutter")
        XCTAssertEqual(left.leading + left.width, 447, "and the text reaches the spread's gutter")
        XCTAssertEqual(right.leading, 0)
        XCTAssertEqual(right.leading + right.width, 447 - ReaderMetrics.minimumGutter)
    }

    /// Where both sides' margins fit, a spread page's text stays centred,
    /// as it was before the gutter side gave up its minimum.
    func test_spreadPage_narrowerMarginsStayCentred() {
        for side in [HorizontalEdge.leading, .trailing] {
            let p = ReaderMetrics.textColumnPlacement(containerWidth: 447, widthPercent: 88, fontSize: 18,
                                                      limitLineLength: true, gutterSide: side)
            XCTAssertEqual(p.width, 393)
            XCTAssertEqual(p.leading, 27)
        }
    }

    /// Between Wide and Full the text moves toward the gutter rather than
    /// into the outer side's minimum, and every setting still widens it.
    func test_spreadPage_everyMarginsSettingChangesTheText() {
        let widths = [88.0, 92, 96, 100].map {
            ReaderMetrics.textColumnPlacement(containerWidth: 447, widthPercent: $0, fontSize: 18,
                                              limitLineLength: true, gutterSide: .trailing)
        }
        XCTAssertEqual(Set(widths.map(\.width)).count, widths.count, "\(widths)")
        for p in widths { XCTAssertGreaterThanOrEqual(p.leading, ReaderMetrics.minimumGutter) }
    }

    func test_ipadAndMac_keepThePercentage() {
        let w = ReaderMetrics.textColumnWidth(containerWidth: 1366, widthPercent: 70, fontSize: 18, limitLineLength: false)
        XCTAssertEqual(w, 956, "1366 × 70%, in whole points")
    }
}

/// Page-by-page's two-page spread: when it kicks in, where the gutter goes,
/// and how pages pair up.
final class ReaderSpreadTests: XCTestCase {
    private func page(_ chapter: Int, _ index: Int) -> ChapterPage {
        ChapterPage(id: "c\(chapter)-p\(index)", chapterIndex: chapter, pageIndex: index, paragraphIndices: 0..<1)
    }

    func test_portraitPhone_staysOnePage() {
        XCTAssertNil(ReaderSpread.layout(containerSize: CGSize(width: 402, height: 800), fold: nil))
    }

    func test_iPadPortrait_staysOnePage() {
        // Wide enough, but taller than it is wide.
        XCTAssertNil(ReaderSpread.layout(containerSize: CGSize(width: 1032, height: 1300), fold: nil))
    }

    func test_landscape_splitsAroundTheCenter() throws {
        let layout = try XCTUnwrap(ReaderSpread.layout(containerSize: CGSize(width: 1000, height: 700), fold: nil))
        XCTAssertEqual((layout.gutter.lowerBound + layout.gutter.upperBound) / 2, 500)
        XCTAssertEqual(layout.gutter.upperBound - layout.gutter.lowerBound, ReaderSpread.minimumGutter)
        XCTAssertEqual(layout.leftX + layout.pageWidth, layout.gutter.lowerBound)
        XCTAssertLessThanOrEqual(layout.gutter.upperBound + layout.pageWidth, 1000)
    }

    func test_duoFold_becomesTheGutter() throws {
        // A fold slightly off center: the gutter follows it, and both pages
        // keep the same width (they paginate identically).
        let fold = CGRect(x: 470, y: 0, width: 20, height: 700)
        let layout = try XCTUnwrap(ReaderSpread.layout(containerSize: CGSize(width: 1000, height: 700), fold: fold))
        XCTAssertEqual((layout.gutter.lowerBound + layout.gutter.upperBound) / 2, fold.midX)
        XCTAssertEqual(layout.pageWidth, floor(min(layout.gutter.lowerBound, 1000 - layout.gutter.upperBound)))
    }

    func test_horizontalOrEdgeRegion_isNotTreatedAsTheFold() throws {
        let sideways = CGRect(x: 0, y: 340, width: 1000, height: 20)
        let edge = CGRect(x: 960, y: 0, width: 40, height: 700)
        for region in [sideways, edge] {
            let layout = try XCTUnwrap(ReaderSpread.layout(containerSize: CGSize(width: 1000, height: 700), fold: region))
            XCTAssertEqual((layout.gutter.lowerBound + layout.gutter.upperBound) / 2, 500)
        }
    }

    func test_pagesPairWithinEachChapter() {
        let pages = [page(1, 0), page(1, 1), page(1, 2), page(2, 0), page(2, 1)]
        let spreads = ReaderSpread.spreads(from: pages)
        XCTAssertEqual(spreads.map(\.left.id), ["c1-p0", "c1-p2", "c2-p0"])
        XCTAssertEqual(spreads.map { $0.right?.id }, ["c1-p1", nil, "c2-p1"])
    }

    func test_aKeptPageOpensASpread() {
        // Re-paginating keeps the page on screen in place; in a spread it has
        // to stay on the left, so the page before it may stand alone.
        var kept = page(1, 3)
        kept.startsSpread = true
        let spreads = ReaderSpread.spreads(from: [page(1, 0), page(1, 1), page(1, 2), kept, page(1, 4)])
        XCTAssertEqual(spreads.map(\.left.id), ["c1-p0", "c1-p2", "c1-p3"])
        XCTAssertEqual(spreads.map { $0.right?.id }, ["c1-p1", nil, "c1-p4"])
    }

    func test_spreadFindsEitherOfItsPages() {
        let spread = ReaderSpread.spreads(from: [page(1, 0), page(1, 1)])[0]
        XCTAssertTrue(spread.contains("c1-p0"))
        XCTAssertTrue(spread.contains("c1-p1"))
        XCTAssertFalse(spread.contains("c1-p2"))
        XCTAssertEqual(spread.id, "c1-p0")
    }
}


/// Which side insets the reader runs under (`RunUnderSideColumn`).
final class ReaderSideColumnTests: XCTestCase {
    private func edges(leading: CGFloat, trailing: CGFloat, isPhone: Bool = true,
                       compactHeight: Bool = false) -> Edge.Set {
        RunUnderSideColumn.columnEdges(EdgeInsets(top: 0, leading: leading, bottom: 0, trailing: trailing),
                                        isPhone: isPhone, compactHeight: compactHeight)
    }

    func test_duoColumn_isRunUnder() {
        XCTAssertEqual(edges(leading: 0, trailing: 64), .trailing)
        XCTAssertEqual(edges(leading: 64, trailing: 0), .leading)
    }

    func test_duoColumnBesideASidebar_onlyTheColumnIsRunUnder() {
        XCTAssertEqual(edges(leading: 320, trailing: 64), .trailing)
    }

    func test_landscapeNotch_isKept() {
        XCTAssertEqual(edges(leading: 62, trailing: 62), [])
        // An iPhone in landscape, whichever side its sensor housing is on.
        XCTAssertEqual(edges(leading: 62, trailing: 0, compactHeight: true), [])
        XCTAssertEqual(edges(leading: 0, trailing: 62, compactHeight: true), [])
    }

    func test_noInsets_orASidebarAlone_changeNothing() {
        XCTAssertEqual(edges(leading: 0, trailing: 0), [])
        XCTAssertEqual(edges(leading: 320, trailing: 0), [])
    }

    func test_iPadAndMac_keepTheirInsets() {
        XCTAssertEqual(edges(leading: 0, trailing: 64, isPhone: false), [])
    }

    // The folded Duo's outer display: the camera sits in the 84 pt column,
    // and the window keeps reporting that inset with the status bar hidden.
    private let foldedColumn = SideColumn(edges: .trailing, trailing: 84)

    func test_fullScreen_keepsTheTextClearOfAColumnTheWindowStillReports() {
        XCTAssertEqual(SideColumn.whileHidden(foldedColumn, reported: foldedColumn), foldedColumn,
                       "the text ran under the camera when full screen dropped the column")
    }

    func test_fullScreen_dropsAColumnTheWindowNoLongerReports() {
        XCTAssertEqual(SideColumn.whileHidden(foldedColumn, reported: .empty),
                       SideColumn(edges: .trailing))
    }

    func test_fullScreen_keepsOnlyWhatIsStillReported() {
        let narrower = SideColumn(edges: .trailing, trailing: 40)
        XCTAssertEqual(SideColumn.whileHidden(foldedColumn, reported: narrower), narrower)
        // A column on the other side now isn't this page's.
        XCTAssertEqual(SideColumn.whileHidden(foldedColumn, reported: SideColumn(edges: .leading, leading: 84)),
                       SideColumn(edges: .trailing))
    }

    func test_hiddenControls_holdTheColumn_exceptInLandscape() {
        // Hiding the status bar may take the inset away: hold the column.
        XCTAssertFalse(RunUnderSideColumn.applies(.empty, controlsHidden: true, compactHeight: false))
        XCTAssertTrue(RunUnderSideColumn.applies(foldedColumn, controlsHidden: true, compactHeight: false))
        XCTAssertTrue(RunUnderSideColumn.applies(.empty, controlsHidden: false, compactHeight: false))
        // Turned to landscape in full screen: a held column ran the page
        // footer under the folded Duo's camera once the controls came back.
        XCTAssertTrue(RunUnderSideColumn.applies(.empty, controlsHidden: true, compactHeight: true))
    }
}

/// Page-by-page's frame with the controls hidden:
/// the page takes the empty bar's room at the top instead of a blank margin.
@MainActor
final class HiddenControlsFrameTests: XCTestCase {
    func test_growsUpToTheStatusBar() {
        // iPhone 17: status bar to 62 pt, the bar to 116 pt, page to 790 pt.
        let up = CGRect(x: 0, y: 116, width: 402, height: 674)
        let filled = HoldStillWhileHidden.filledTop(up, windowTop: 62)
        XCTAssertEqual(filled, CGRect(x: 0, y: 62, width: 402, height: 728))
    }

    func test_keepsTheMinimumTopWhereTheWindowReportsNone() {
        // An iPad keeps its status bar's 24 pt; an iPhone in landscape
        // reports no top safe area.
        let up = CGRect(x: 320, y: 74, width: 700, height: 1000)
        XCTAssertEqual(HoldStillWhileHidden.filledTop(up, windowTop: 24).minY, 24)
        let landscape = HoldStillWhileHidden.filledTop(CGRect(x: 62, y: 32, width: 750, height: 300), windowTop: 0)
        XCTAssertEqual(landscape.minY, HoldStillWhileHidden.minimumTop)
        XCTAssertEqual(landscape.maxY, 332, "the foot stays put")
    }

    func test_aPageAlreadyAtTheTop_staysPut() {
        // iPhone Duo folded: the bar is a strip at the side, nothing on top.
        let up = CGRect(x: 0, y: 0, width: 434, height: 900)
        XCTAssertEqual(HoldStillWhileHidden.filledTop(up, windowTop: 20), up)
    }

    func test_withoutThePageNumber_growsDownIntoTheFootersRoom() {
        // iPhone 17: the page to 790 pt over a 28 pt footer; with Page number
        // in full screen off the footer goes and the area ends at 818 pt,
        // above the home indicator.
        let up = CGRect(x: 0, y: 116, width: 402, height: 674)
        let filled = HoldStillWhileHidden.filledBottom(up, liveBottom: 818)
        XCTAssertEqual(filled, CGRect(x: 0, y: 116, width: 402, height: 702))
        // Both ends: the bar's room at the top and the footer's at the bottom.
        let both = HoldStillWhileHidden.filledTop(filled, windowTop: 62)
        XCTAssertEqual(both, CGRect(x: 0, y: 62, width: 402, height: 756))
    }

    func test_aShorterLiveArea_neverShrinksTheHeldFrame() {
        // The footer still there (the setting on), or a moment's smaller area:
        // the held frame keeps its foot.
        let up = CGRect(x: 0, y: 116, width: 402, height: 674)
        XCTAssertEqual(HoldStillWhileHidden.filledBottom(up, liveBottom: 790), up)
        XCTAssertEqual(HoldStillWhileHidden.filledBottom(up, liveBottom: 700), up)
    }
}

/// Page-by-page's page height: pages fill the page area on screen, shrink at
/// once and grow only once the area settles. The heights are an iPhone's page
/// area: 700 with the controls up, 784 with them hidden.
final class PageAreaTrackerTests: XCTestCase {
    func test_shrinksAtOnce() {
        var tracker = PageAreaTracker()
        tracker.reset(to: 700, controlsUp: true)
        tracker.observe(650, controlsUp: true)
        XCTAssertEqual(tracker.pageHeight, 650)
    }

    func test_aMomentsSmallerArea_growsBackOnceSettled() {
        // A short first layout (a transition) used to stick for good, leaving
        // blank space at the foot of every page.
        var tracker = PageAreaTracker()
        tracker.reset(to: 530, controlsUp: true)
        tracker.observe(700, controlsUp: true)
        XCTAssertEqual(tracker.pageHeight, 530, "growing waits for the area to settle")
        tracker.settle(700)
        XCTAssertEqual(tracker.pageHeight, 700)
    }

    func test_theSidebarClosingInFullScreen_keepsTheControlsUpHeight() {
        // iPad in landscape: full screen closes the sidebar, a new width.
        // One page or two stays decided on the controls-up height.
        var tracker = PageAreaTracker()
        tracker.reset(to: 700, controlsUp: true)
        tracker.observe(784, controlsUp: false)
        tracker.newWidth(784)
        XCTAssertEqual(tracker.pageHeight, 784)
        XCTAssertEqual(tracker.spreadDecisionHeight, 700)
    }

    func test_hidingTheControls_growsPagesToFillTheScreen() {
        // Pages used to stay at the controls-up height, leaving the controls'
        // room blank at the foot of every page while they were hidden.
        var tracker = PageAreaTracker()
        tracker.reset(to: 700, controlsUp: true)
        tracker.observe(784, controlsUp: false)
        XCTAssertEqual(tracker.pageHeight, 700, "growing waits for the bars to finish animating")
        tracker.settle(784)
        XCTAssertEqual(tracker.pageHeight, 784)
    }

    func test_showingTheControls_shrinksPagesAtOnce() {
        // Or the page's last lines would sit under the page footer.
        var tracker = PageAreaTracker()
        tracker.reset(to: 784, controlsUp: false)
        tracker.observe(700, controlsUp: true)
        XCTAssertEqual(tracker.pageHeight, 700)
        tracker.settle(700)
        XCTAssertEqual(tracker.pageHeight, 700)
    }

    func test_narrationBar_shrinksPagesUntilItCloses() {
        var tracker = PageAreaTracker()
        tracker.reset(to: 700, controlsUp: true)
        tracker.observe(660, controlsUp: true)
        tracker.settle(660)
        XCTAssertEqual(tracker.pageHeight, 660)
        tracker.observe(700, controlsUp: true)
        tracker.settle(700)
        XCTAssertEqual(tracker.pageHeight, 700)
    }

    func test_fullScreen_keepsOnePageOrTwo() {
        // An iPad in landscape beside the sidebar: a two-page spread with the
        // controls up, but full screen's extra height made the area too square
        // for two pages, so hiding the controls switched to one page.
        let width: CGFloat = 1056
        var tracker = PageAreaTracker()
        tracker.reset(to: 910, controlsUp: true)
        XCTAssertNotNil(ReaderSpread.layout(containerSize: CGSize(width: width, height: tracker.spreadDecisionHeight), fold: nil))
        tracker.observe(988, controlsUp: false)
        tracker.settle(988)
        XCTAssertEqual(tracker.pageHeight, 988, "full screen fills the screen")
        XCTAssertNil(ReaderSpread.layout(containerSize: CGSize(width: width, height: 988), fold: nil),
                     "the full-screen area alone would mean one page")
        XCTAssertEqual(tracker.spreadDecisionHeight, 910)
        XCTAssertNotNil(ReaderSpread.layout(containerSize: CGSize(width: width, height: tracker.spreadDecisionHeight), fold: nil),
                        "still two pages in full screen")
    }

    func test_newWindowSize_startsOver() {
        var tracker = PageAreaTracker()
        tracker.reset(to: 700, controlsUp: true)
        tracker.reset(to: 330, controlsUp: true)
        XCTAssertEqual(tracker.pageHeight, 330)
        tracker.observe(300, controlsUp: true)
        XCTAssertEqual(tracker.pageHeight, 300)
        tracker.settle(330)
        XCTAssertEqual(tracker.pageHeight, 330)
    }
}

/// Page-by-page pagination on every screen the app runs on, so a layout change
/// made for one (iPhone Duo's spread, a Mac window) can't quietly break the
/// others: every sentence lands on exactly one page, and each page, as SwiftUI
/// draws it, neither runs past its page area nor (but a chapter's last) leaves
/// a band of blank space. CI runs it on an iPhone, an iPad and the Mac, so
/// text is laid out with each platform's own metrics.
@MainActor
final class ReaderPaginationTests: XCTestCase {
    struct Device {
        let name: String
        /// The page container: its width × its height with the reader
        /// controls (nav bar, page footer) up.
        let pageArea: CGSize
        /// Phone settings cap line length (see ReaderMetrics.textColumnWidth).
        let isPhone: Bool
        /// iPhone Duo's fold, in the page container's space.
        var fold: CGRect? = nil
    }

    static let devices: [Device] = [
        Device(name: "iPhone SE", pageArea: CGSize(width: 375, height: 570), isPhone: true),
        Device(name: "iPhone 17", pageArea: CGSize(width: 402, height: 694), isPhone: true),
        Device(name: "iPhone 17 Pro Max", pageArea: CGSize(width: 440, height: 776), isPhone: true),
        Device(name: "iPhone 17 Pro Max landscape", pageArea: CGSize(width: 832, height: 357), isPhone: true),
        Device(name: "iPhone Duo folded", pageArea: CGSize(width: 466, height: 520), isPhone: true),
        Device(name: "iPhone Duo unfolded", pageArea: CGSize(width: 880, height: 600), isPhone: true,
               fold: CGRect(x: 465, y: 0, width: 20, height: 600)),
        Device(name: "iPad mini", pageArea: CGSize(width: 744, height: 1009), isPhone: false),
        Device(name: "iPad Pro 13-inch", pageArea: CGSize(width: 1032, height: 1252), isPhone: false),
        Device(name: "iPad Pro 13-inch landscape", pageArea: CGSize(width: 1376, height: 908), isPhone: false),
        Device(name: "Mac window", pageArea: CGSize(width: 1280, height: 718), isPhone: false),
    ]

    struct Typography {
        let name: String
        let family: ReaderFontFamily
        let fontSize: CGFloat
        let lineSpacing: CGFloat
        let paragraphSpacing: CGFloat
        let kerning: CGFloat
        let bold: Bool
        /// One-page margins (two-page spreads use their own default).
        let widthPercent: Double
    }

    static let typographies: [Typography] = [
        Typography(name: "default", family: .newYork, fontSize: CGFloat(ReaderMetrics.defaultFontSize),
                   lineSpacing: CGFloat(ReaderMetrics.defaultLineSpacing),
                   paragraphSpacing: CGFloat(ReaderMetrics.defaultParagraphSpacing),
                   kerning: 0, bold: false, widthPercent: 70),
        Typography(name: "small sans", family: .sans, fontSize: 13, lineSpacing: 2, paragraphSpacing: 8,
                   kerning: 0, bold: false, widthPercent: 90),
        Typography(name: "huge bold serif", family: .serif, fontSize: 27, lineSpacing: 12, paragraphSpacing: 30,
                   kerning: 1.5, bold: true, widthPercent: 100),
        // The largest size the slider allows, as an accessibility text size
        // brings it (#174).
        Typography(name: "maximum bold", family: .newYork, fontSize: CGFloat(ReaderMetrics.fontSizeRange.upperBound),
                   lineSpacing: CGFloat(ReaderMetrics.defaultLineSpacing),
                   paragraphSpacing: CGFloat(ReaderMetrics.defaultParagraphSpacing),
                   kerning: 0, bold: true, widthPercent: 90),
    ]

    /// ~3,000 words of plain prose: paragraphs of one to twelve sentences,
    /// dialogue, a little emphasis. Several pages on any screen.
    static let chapterHTML: String = {
        let words = ["the", "rain", "had", "not", "stopped", "since", "morning", "and", "she", "walked",
                     "along", "river", "with", "her", "hands", "deep", "in", "pockets", "of", "an", "old",
                     "coat", "that", "smelled", "faintly", "woodsmoke", "library", "dust", "quiet",
                     "because", "remembered", "everything", "he", "said", "about", "staying", "still",
                     "when", "world", "goes", "sideways", "understanding", "a", "to", "was"]
        var seed: UInt64 = 42
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        func sentence() -> String {
            let text = (0..<(4 + next(22))).map { _ in words[next(words.count)] }.joined(separator: " ")
            return text.prefix(1).uppercased() + String(text.dropFirst()) + [".", ".", ".", "?", "!"][next(5)]
        }
        var paragraphs: [String] = []
        for i in 0..<70 {
            var text = (0..<(i % 9 == 0 ? 12 : 1 + next(5))).map { _ in sentence() }.joined(separator: " ")
            if i % 6 == 3 { text = "\u{201C}\(sentence())\u{201D} he said." }
            if i % 11 == 5 { text = "<em>\(text)</em>" }
            paragraphs.append("<p>\(text)</p>")
        }
        return paragraphs.joined()
    }()

    private struct Layout {
        let columnWidth: CGFloat
        /// The page's height for content, inside its top and bottom margins.
        let viewportHeight: CGFloat
        let pagesOnScreen: Int
    }

    private func layout(_ device: Device, _ type: Typography) -> Layout {
        // As ReaderView.pageByPageBody: a two-page spread when the window is
        // wide enough, both pages paginated at the spread's page width.
        let spread = ReaderSpread.layout(containerSize: device.pageArea, fold: device.fold)
        let percent = spread == nil ? type.widthPercent : ReaderSpread.defaultWidthPercent
        let width = ReaderMetrics.textColumnWidth(containerWidth: spread?.pageWidth ?? device.pageArea.width,
                                                  widthPercent: percent, fontSize: Double(type.fontSize),
                                                  limitLineLength: device.isPhone,
                                                  gutters: spread == nil ? 2 : 1)
        return Layout(columnWidth: width,
                      viewportHeight: device.pageArea.height - 2 * ReaderView.pageVerticalMargin,
                      pagesOnScreen: spread == nil ? 1 : 2)
    }

    private struct Pagination {
        let pages: [ChapterPage]
        let atoms: [ParagraphAtom]
        let chapterHeaderHeight: CGFloat
        /// The chapter header leaves no room under it for the chapter's first
        /// word (the largest text sizes on a short page), so it gets a page to itself.
        var headerFillsPage = false
    }

    /// A chapter after the first (chapter 1 adds the work's title page).
    /// `checked: false` paginates as the chapters either side of the one
    /// being read are on iOS: by boundingRect alone.
    private func paginate(_ type: Typography, _ layout: Layout, isFirstChapter: Bool = false,
                          startingAt start: PageStart? = nil, checked: Bool = true) -> Pagination {
        var atoms = ReaderPaginator.atoms(fromChapterHTML: Self.chapterHTML, includeImages: false)
        let header = ReaderPaginator.estimateChapterHeaderHeight(
            title: "The Long Way Round", width: layout.columnWidth, fontSize: type.fontSize, fontFamily: type.family)
        let titleHeader = ReaderPaginator.estimateTitleHeaderHeight(
            title: "A Fixture Work", author: "tester", authorUsername: "tester", summary: nil,
            width: layout.columnWidth, fontSize: type.fontSize, fontFamily: type.family)
        let pages = ReaderPaginator.paginateChapter(
            chapterIndex: isFirstChapter ? 1 : 2, atoms: &atoms, width: layout.columnWidth,
            viewportHeight: layout.viewportHeight, titleHeaderHeight: titleHeader, chapterHeaderHeight: header,
            isFirstChapter: isFirstChapter, showChapterHeader: true, fontSize: type.fontSize,
            fontFamily: type.family, lineSpacing: type.lineSpacing, paragraphSpacing: type.paragraphSpacing,
            kerning: type.kerning, boldText: type.bold,
            // As ReaderView does for the chapter being read: check every
            // page against SwiftUI's layout.
            drawnHeight: checked ? drawn(type, layout) : nil,
            startingAt: start)
        let room = layout.viewportHeight - header
        let reserve = checked ? ReaderPaginator.reserve : ReaderPaginator.uncheckedReserve(room)
        let firstWord = ReaderPaginator.calculateHeight(
            for: ReaderPaginator.firstWord(of: atoms[0]), width: layout.columnWidth, fontSize: type.fontSize,
            fontFamily: type.family, lineSpacing: type.lineSpacing, kerning: type.kerning, boldText: type.bold)
        return Pagination(pages: pages, atoms: atoms, chapterHeaderHeight: header,
                          headerFillsPage: firstWord + 1 > room - reserve)
    }

    /// SwiftUI's layout of a page's text, in ReaderPageCell's own view.
    private func drawn(_ type: Typography, _ layout: Layout) -> ReaderPaginator.DrawnHeight {
        ReaderPaginator.drawnHeightMeasure(width: layout.columnWidth, fontSize: type.fontSize,
                                           fontFamily: type.family, lineSpacing: type.lineSpacing,
                                           paragraphSpacing: type.paragraphSpacing, kerning: type.kerning,
                                           boldText: type.bold)
    }

    /// The page's height as SwiftUI draws it, with the chapter heading's
    /// (estimated) height on the chapter's first page.
    private func drawnHeight(_ page: ChapterPage, in result: Pagination, _ measure: ReaderPaginator.DrawnHeight) -> CGFloat {
        measure(result.atoms, page.paragraphIndices) + (page.pageIndex == 0 ? result.chapterHeaderHeight : 0)
    }

    /// The most blank space a full page may leave: the paginator's rounding
    /// margin, plus a paragraph gap and a line that didn't fit (a paragraph
    /// may start with a single line at the foot of a page, so nothing more).
    private func fillTolerance(_ type: Typography, _ layout: Layout) -> CGFloat {
        let oneLine = ReaderPaginator.atoms(fromChapterHTML: "<p>Ag</p>", includeImages: false)
        let measure = drawn(type, layout)
        let line = measure(oneLine, 0..<oneLine.count) + type.lineSpacing
        // A word wider than the column (the largest text sizes on a narrow
        // phone) wraps onto two lines and can't be split at a space, so it may
        // leave that much blank instead.
        let words = Set(ReaderPaginator.atoms(fromChapterHTML: Self.chapterHTML, includeImages: false)
            .flatMap { String($0.text.characters).split(separator: " ").map(String.init) })
        let longest = words.sorted { $0.count > $1.count }.prefix(5).map { word -> CGFloat in
            let atoms = ReaderPaginator.atoms(fromChapterHTML: "<p><b>\(word)</b></p>", includeImages: false)
            return measure(atoms, 0..<atoms.count) + type.lineSpacing
        }.max() ?? 0
        return ReaderPaginator.reserve + type.paragraphSpacing + max(line, longest) + 1
    }


    private func assertEverySentenceOnOnePage(_ result: Pagination, _ label: String,
                                              file: StaticString = #filePath, line: UInt = #line) {
        var next = 0
        for page in result.pages {
            XCTAssertEqual(page.paragraphIndices.lowerBound, next, "\(label): gap or overlap before page \(page.pageIndex)",
                           file: file, line: line)
            // Only a chapter header with no room for a line under it has a page
            // to itself (these are later chapters, so the header is on page 0).
            if !(result.headerFillsPage && page.pageIndex == 0) {
                XCTAssertFalse(page.paragraphIndices.isEmpty, "\(label): empty page \(page.pageIndex)",
                               file: file, line: line)
            }
            next = page.paragraphIndices.upperBound
        }
        XCTAssertEqual(next, result.atoms.count, "\(label): sentences missing from the last page", file: file, line: line)
    }

    private func assertPagesFit(_ result: Pagination, _ type: Typography, _ layout: Layout, _ label: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        let measure = drawn(type, layout)
        for page in result.pages {
            let height = drawnHeight(page, in: result, measure)
            XCTAssertLessThanOrEqual(height, layout.viewportHeight,
                                     "\(label): page \(page.pageIndex) draws \(height - layout.viewportHeight) pt past its area",
                                     file: file, line: line)
        }
    }

    private func assertPagesFull<Pages: Sequence<ChapterPage>>(
        _ pages: Pages, in result: Pagination, _ type: Typography, _ layout: Layout, _ label: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let measure = drawn(type, layout)
        let tolerance = fillTolerance(type, layout)
        for page in pages {
            let blank = layout.viewportHeight - drawnHeight(page, in: result, measure)
            XCTAssertLessThanOrEqual(blank, tolerance,
                                     "\(label): page \(page.pageIndex) leaves \(blank) pt blank (allowed \(tolerance))",
                                     file: file, line: line)
        }
    }

    private func forEachLayout(_ body: (Device, Typography, Layout, String) throws -> Void) rethrows {
        for device in Self.devices {
            for type in Self.typographies {
                try body(device, type, layout(device, type), "\(device.name), \(type.name)")
            }
        }
    }

    func test_twoPageSpread_onlyOnWideWindows() {
        let spreads = Self.devices.filter { layout($0, Self.typographies[0]).pagesOnScreen == 2 }.map(\.name)
        XCTAssertEqual(spreads, ["iPhone 17 Pro Max landscape", "iPhone Duo unfolded",
                                 "iPad Pro 13-inch landscape", "Mac window"])
    }

    func test_everySentenceLandsOnExactlyOnePage() {
        forEachLayout { _, type, layout, label in
            let result = paginate(type, layout)
            XCTAssertGreaterThanOrEqual(result.pages.count, 3, "\(label): the fixture should span several pages")
            assertEverySentenceOnOnePage(result, label)
        }
    }

    func test_firstChapter_opensOnTheTitlePage() {
        forEachLayout { _, type, layout, label in
            let pages = paginate(type, layout, isFirstChapter: true).pages
            XCTAssertEqual(pages.first?.paragraphIndices, 0..<0, "\(label): page 0 is the title page")
            XCTAssertEqual(pages.dropFirst().first?.paragraphIndices.lowerBound, 0, "\(label): text starts on page 1")
        }
    }

    func test_pagesFitTheirPageArea() {
        // Runs past it and the page's last lines sit under the footer.
        forEachLayout { _, type, layout, label in
            assertPagesFit(paginate(type, layout), type, layout, label)
        }
    }

    func test_uncheckedPages_stillFitTheirPageArea() throws {
        // The chapters either side of the one being read skip the check
        // against SwiftUI's layout on iOS (they're re-paginated, checked, once
        // reached); boundingRect's headroom must keep them on screen meanwhile.
        try XCTSkipIf(ReaderPaginator.checksAdjacentChapters, "this platform checks every chapter")
        forEachLayout { _, type, layout, label in
            assertPagesFit(paginate(type, layout, checked: false), type, layout, "\(label), unchecked")
        }
    }

    func test_pagesFillTheirPageArea() {
        // The blank-band regression: every page but a chapter's last is full.
        forEachLayout { _, type, layout, label in
            let result = paginate(type, layout)
            assertPagesFull(result.pages.dropLast(), in: result, type, layout, label)
        }
    }

    func test_repaginatingFromOneOfItsOwnPageBreaks_changesNothing() {
        // Re-opening on a page, or a re-pagination that doesn't change the page
        // area: the same pages, paired into spreads as before (a kept page
        // only opens a spread of its own when pairing would put it on the right).
        forEachLayout { _, type, layout, label in
            let before = paginate(type, layout, isFirstChapter: true)
            let lefts = before.pages.filter { $0.pageIndex % 2 == 0 && !$0.paragraphIndices.isEmpty }
            guard let start = ReaderPaginator.start(of: lefts[lefts.count / 2], atoms: before.atoms) else {
                return XCTFail("\(label): no text on a mid-chapter page")
            }
            let after = paginate(type, layout, isFirstChapter: true, startingAt: start)
            XCTAssertEqual(after.pages.map(\.paragraphIndices), before.pages.map(\.paragraphIndices), label)
            XCTAssertFalse(after.pages.contains(where: \.startsSpread), "\(label): a spread re-paired")
        }
    }

    /// The nav bar and page footer on an iPhone: what the page area gains when
    /// the controls hide, and loses when they show.
    static let controlsHeight: CGFloat = 84

    func test_showingOrHidingTheControls_keepsThePageInPlace() throws {
        // Pages fill the area on screen either way: hiding the controls used to
        // leave their room blank at the foot of every page. Re-paginating starts
        // a page where the one on screen did, so it keeps its first line.
        try forEachLayout { _, type, layout, label in
            let before = paginate(type, layout)
            let page = before.pages[before.pages.count / 2]
            let pageStart = try XCTUnwrap(ReaderPaginator.start(of: page, atoms: before.atoms))
            let firstWords = String(before.atoms[page.paragraphIndices.lowerBound].text.characters)
            for change in [Self.controlsHeight, -Self.controlsHeight] {
                let context = "\(label), \(change > 0 ? "controls hidden" : "controls shown")"
                let resized = Layout(columnWidth: layout.columnWidth, viewportHeight: layout.viewportHeight + change,
                                     pagesOnScreen: layout.pagesOnScreen)
                let after = paginate(type, resized, startingAt: pageStart)
                // The page kept in place starts where it did.
                let kept = after.pages.first { ReaderPaginator.start(of: $0, atoms: after.atoms) == pageStart }
                guard let keptPage = kept else {
                    XCTFail("\(context): no page starts where the one on screen did")
                    continue
                }
                let keptWords = String(after.atoms[keptPage.paragraphIndices.lowerBound].text.characters)
                let n = min(firstWords.count, keptWords.count)
                XCTAssertEqual(keptWords.prefix(n), firstWords.prefix(n), "\(context): the kept page opens with the same words")
                assertEverySentenceOnOnePage(after, context)
                assertPagesFit(after, type, resized, context)
                // From the kept page on, pages fill the new area (the one before it may be short).
                assertPagesFull(after.pages.drop { $0.id != keptPage.id }.dropLast(), in: after, type, resized, context)
                if layout.pagesOnScreen == 2 {
                    XCTAssertTrue(ReaderSpread.spreads(from: after.pages).contains { $0.left.id == keptPage.id },
                                  "\(context): the kept page stays on the left of its spread")
                }
            }
        }
    }

    func test_pagesTurnedWhileRepaginating_stayOnThePageReached() throws {
        // A long one-shot re-paginates in slices while the old pages stay up
        // and turning (#164). The new pages break where the page on screen was
        // when it started; the page the reader turned to since is found in them.
        try forEachLayout { _, type, layout, label in
            let before = paginate(type, layout)
            let started = before.pages[before.pages.count / 3]
            let reached = before.pages[before.pages.count * 2 / 3]
            let start = try XCTUnwrap(ReaderPaginator.start(of: started, atoms: before.atoms))
            let moved = try XCTUnwrap(ReaderPaginator.start(of: reached, atoms: before.atoms))
            let resized = Layout(columnWidth: layout.columnWidth,
                                 viewportHeight: layout.viewportHeight - Self.controlsHeight,
                                 pagesOnScreen: layout.pagesOnScreen)
            let after = paginate(type, resized, startingAt: start)
            let page = try XCTUnwrap(ReaderPaginator.page(containing: moved, in: after.pages, atoms: after.atoms),
                                     "\(label): no page holds the place reached")
            // The page found starts at or before the place reached, and the
            // next one after it.
            func key(_ s: PageStart) -> (Int, Int, Int) { (s.paragraph, s.sentence, s.offset) }
            let pageStart = try XCTUnwrap(ReaderPaginator.start(of: page, atoms: after.atoms))
            XCTAssertTrue(key(pageStart) <= key(moved), "\(label): the page found starts after the place reached")
            if let i = after.pages.firstIndex(of: page), i + 1 < after.pages.count {
                let next = try XCTUnwrap(ReaderPaginator.start(of: after.pages[i + 1], atoms: after.atoms))
                XCTAssertTrue(key(next) > key(moved), "\(label): the place reached is on a later page")
            }
        }
    }

    func test_refittingNearTheReader_makesThePagesTheFullPaginationMakesThere() throws {
        // A long one-shot's page area changes (the controls, a resize): the
        // pages near the one on screen are refitted first, the rest keep
        // their old pages until the whole chapter is paginated again (#349).
        try forEachLayout { _, type, layout, label in
            let before = paginate(type, layout)
            let page = before.pages[before.pages.count / 2]
            let start = try XCTUnwrap(ReaderPaginator.start(of: page, atoms: before.atoms))
            for change in [Self.controlsHeight, -Self.controlsHeight] {
                let context = "\(label), \(change > 0 ? "controls hidden" : "controls shown")"
                let resized = Layout(columnWidth: layout.columnWidth, viewportHeight: layout.viewportHeight + change,
                                     pagesOnScreen: layout.pagesOnScreen)
                let full = paginate(type, resized, startingAt: start)
                var refit = try XCTUnwrap(NearbyRefit(
                    chapterIndex: 2, oldPages: before.pages, oldAtoms: before.atoms,
                    sourceAtoms: ReaderPaginator.atoms(fromChapterHTML: Self.chapterHTML, includeImages: false),
                    start: start, width: resized.columnWidth, viewportHeight: resized.viewportHeight,
                    chapterHeaderHeight: before.chapterHeaderHeight, isFirstChapter: false, showChapterHeader: true,
                    fontSize: type.fontSize, fontFamily: type.family, lineSpacing: type.lineSpacing,
                    paragraphSpacing: type.paragraphSpacing, kerning: type.kerning, boldText: type.bold,
                    drawnHeight: drawn(type, resized), pagesBefore: 1, pagesAfter: 2), "\(context): no refit")
                while refit.packNextPage() {}
                // The pages before the refitted ones are the old pagination's,
                // so a header-only page 0 there stays (#174).
                let result = Pagination(pages: refit.pages, atoms: refit.atoms,
                                        chapterHeaderHeight: before.chapterHeaderHeight,
                                        headerFillsPage: before.headerFillsPage)

                // Every sentence once, the chapter's text unchanged, and pages
                // numbered from the chapter's start.
                assertEverySentenceOnOnePage(result, context)
                XCTAssertEqual(result.pages.map(\.pageIndex), Array(0..<result.pages.count), "\(context): page numbers")
                XCTAssertEqual(result.pages.map(\.id), result.pages.map { "c2-p\($0.pageIndex)" }, "\(context): page ids")
                XCTAssertEqual(paragraphTexts(result.atoms), paragraphTexts(full.atoms), "\(context): the text changed")

                // The page on screen keeps its place, and from it on the
                // refitted pages are the full pagination's (but the last,
                // which stops short of the next old page).
                let keptId = try XCTUnwrap(refit.keptPageId, "\(context): no page starts where the one on screen did")
                let refitted = Array(refit.refittedPages.drop { $0.id != keptId })
                let fullKept = try XCTUnwrap(full.pages.first { ReaderPaginator.start(of: $0, atoms: full.atoms) == start })
                let fullFromKept = Array(full.pages.drop { $0.id != fullKept.id })
                XCTAssertFalse(refitted.isEmpty, context)
                for (mine, theirs) in zip(refitted.dropLast(), fullFromKept) {
                    XCTAssertEqual(text(mine, result.atoms), text(theirs, full.atoms),
                                   "\(context): refitted page \(mine.pageIndex) differs from the full pagination's")
                }
                assertPagesFit(Pagination(pages: refit.refittedPages, atoms: result.atoms,
                                          chapterHeaderHeight: before.chapterHeaderHeight), type, resized, context)
                assertPagesFull(refitted.dropLast(), in: result, type, resized, context)
                if layout.pagesOnScreen == 2 {
                    XCTAssertTrue(ReaderSpread.spreads(from: result.pages).contains { $0.left.id == keptId },
                                  "\(context): the kept page stays on the left of its spread")
                }
            }
        }
    }

    func test_refittingNearTheReader_needsThePageOnScreenToBeAPageBreak() {
        let type = Self.typographies[0]
        let layout = layout(Self.devices[1], type)
        let before = paginate(type, layout)
        let page = before.pages[before.pages.count / 2]
        let atom = before.atoms[page.paragraphIndices.lowerBound]
        // A place partway into the page: not where any old page starts.
        let inside = PageStart(chapter: 2, paragraph: atom.originalParagraphIndex, sentence: atom.sentenceIndex,
                               offset: atom.sentenceOffset + 1)
        XCTAssertNil(NearbyRefit(
            chapterIndex: 2, oldPages: before.pages, oldAtoms: before.atoms,
            sourceAtoms: ReaderPaginator.atoms(fromChapterHTML: Self.chapterHTML, includeImages: false),
            start: inside, width: layout.columnWidth, viewportHeight: layout.viewportHeight,
            chapterHeaderHeight: before.chapterHeaderHeight, isFirstChapter: false, showChapterHeader: true,
            fontSize: type.fontSize, fontFamily: type.family, lineSpacing: type.lineSpacing,
            paragraphSpacing: type.paragraphSpacing, kerning: type.kerning, boldText: type.bold,
            drawnHeight: nil))
    }

    func test_onlyAChangedPageArea_refitsNearTheReader() {
        let content = ChapterContentSignature([AO3ChapterPayload(index: 1, title: "", bodyHTML: "<p>One.</p>")])
        func trigger(fontSize: Double = 17, showImages: Bool = false, chapter: Int = 1,
                     size: CGSize = CGSize(width: 400, height: 700), widthPercent: Double = 70,
                     verticalMargin: CGFloat = 12) -> PaginationTrigger {
            PaginationTrigger(chapter: chapter, fontSize: fontSize, fontFamily: "newYork", widthPercent: widthPercent,
                              lineSpacing: 4, paragraphSpacing: 12, kerning: 0, boldText: false,
                              showImages: showImages, content: content, size: size, sideColumn: .empty,
                              verticalMargin: verticalMargin)
        }
        let base = trigger()
        // The Top & bottom margins setting re-paginates, as a page-area change.
        XCTAssertNotEqual(base, trigger(verticalMargin: 40))
        XCTAssertTrue(base.differsOnlyInPageArea(from: trigger(verticalMargin: 40)))
        XCTAssertTrue(base.differsOnlyInPageArea(from: trigger(size: CGSize(width: 400, height: 616))))
        XCTAssertTrue(base.differsOnlyInPageArea(from: trigger(size: CGSize(width: 900, height: 600), widthPercent: 88)))
        XCTAssertFalse(base.differsOnlyInPageArea(from: trigger(fontSize: 20)))
        XCTAssertFalse(base.differsOnlyInPageArea(from: trigger(showImages: true)), "images move paragraph indices")
        XCTAssertFalse(base.differsOnlyInPageArea(from: trigger(chapter: 2)))
    }

    /// Each paragraph's text as its atoms make it.
    private func paragraphTexts(_ atoms: [ParagraphAtom]) -> [String] {
        Dictionary(grouping: atoms, by: \.originalParagraphIndex).sorted { $0.key < $1.key }
            .map { String(ReaderPageCell.concatenateAtoms($0.value).characters) }
    }

    /// A page's text.
    private func text(_ page: ChapterPage, _ atoms: [ParagraphAtom]) -> String {
        String(ReaderPageCell.concatenateAtoms(Array(atoms[page.paragraphIndices])).characters)
    }

    func test_steppingAChapter_paginatesItAsInOneGo() {
        // ReaderView runs a chapter's pagination a page at a time, pausing
        // between slices; that must make exactly the pages paginateChapter does.
        let type = Self.typographies[0]
        let layout = layout(Self.devices[1], type)
        let whole = paginate(type, layout, isFirstChapter: true)
        let header = ReaderPaginator.estimateChapterHeaderHeight(
            title: "The Long Way Round", width: layout.columnWidth, fontSize: type.fontSize, fontFamily: type.family)
        var run = ChapterPagination(
            chapterIndex: 1, atoms: ReaderPaginator.atoms(fromChapterHTML: Self.chapterHTML, includeImages: false),
            width: layout.columnWidth, viewportHeight: layout.viewportHeight, chapterHeaderHeight: header,
            isFirstChapter: true, showChapterHeader: true, fontSize: type.fontSize, fontFamily: type.family,
            lineSpacing: type.lineSpacing, paragraphSpacing: type.paragraphSpacing, kerning: type.kerning,
            boldText: type.bold, drawnHeight: drawn(type, layout), startingAt: nil)
        var steps = 0
        while run.packNextPage() { steps += 1 }
        XCTAssertFalse(run.packNextPage(), "a finished pagination stays finished")
        XCTAssertEqual(run.pages, whole.pages)
        XCTAssertEqual(run.atoms.map(\.text), whole.atoms.map(\.text))
        // One step a page of text (the title page comes with the first).
        XCTAssertEqual(steps, whole.pages.count - 1)
    }

    func test_aChapterWithNoText_stillGetsItsPage() {
        var run = ChapterPagination(
            chapterIndex: 3, atoms: [], width: 300, viewportHeight: 500, chapterHeaderHeight: 60,
            isFirstChapter: false, showChapterHeader: true, fontSize: 17, fontFamily: .newYork,
            lineSpacing: 4, paragraphSpacing: 12, kerning: 0, boldText: false, drawnHeight: nil, startingAt: nil)
        XCTAssertFalse(run.packNextPage())
        XCTAssertEqual(run.pages.map(\.id), ["c3-p0"])
    }

    func test_parsedAtoms_areReusedUntilTheChapterChanges() {
        let cache = ChapterAtomsCache()
        let chapter = AO3ChapterPayload(index: 1, title: "", bodyHTML: "<p>One. Two.</p><p>Three.</p>")
        let first = cache.atoms(for: chapter, includeImages: false)
        XCTAssertEqual(first.count, 3)
        XCTAssertEqual(cache.atoms(for: chapter, includeImages: false).map(\.id), first.map(\.id), "parsed again")
        XCTAssertNotEqual(cache.atoms(for: chapter, includeImages: true).map(\.id), first.map(\.id),
                          "the images setting changes paragraph indices, so it parses again")
        let edited = AO3ChapterPayload(index: 1, title: "", bodyHTML: "<p>One.</p>")
        XCTAssertEqual(cache.atoms(for: edited, includeImages: false).count, 1)
        let kept = cache.atoms(for: edited, includeImages: false).map(\.id)
        cache.keep(only: [2])
        XCTAssertNotEqual(cache.atoms(for: edited, includeImages: false).map(\.id), kept, "forgotten chapter kept")
    }

    func test_pacer_stopsOnceCancelled() async {
        // Running: every pause (each one a short sleep, with no slice) goes on.
        var pacer = PaginationPacer(slice: .zero)
        let first = await pacer.pause()
        let second = await pacer.pause()
        XCTAssertTrue(first && second, "a running pagination stopped")
        // Cancelled (a newer trigger): the next pause stops it. The task can't
        // start before this test suspends, so it's cancelled by then.
        let task = Task { @MainActor () -> Bool in
            var pacer = PaginationPacer(slice: .zero)
            return await pacer.pause()
        }
        task.cancel()
        let goesOn = await task.value
        XCTAssertFalse(goesOn, "a cancelled pagination went on")
    }
}


/// ⌘+ / ⌘− (Reader → Bigger / Smaller Text) step the reader's text size.
final class ReaderFontSizeStepTests: XCTestCase {
    func test_stepsByAPointEachWay() {
        XCTAssertEqual(ReaderMetrics.steppedFontSize(18, bigger: true), 19)
        XCTAssertEqual(ReaderMetrics.steppedFontSize(18, bigger: false), 17)
    }

    func test_staysInsideTheSlidersRange() {
        let range = ReaderMetrics.fontSizeRange
        XCTAssertEqual(ReaderMetrics.steppedFontSize(range.upperBound, bigger: true), range.upperBound)
        XCTAssertEqual(ReaderMetrics.steppedFontSize(range.lowerBound, bigger: false), range.lowerBound)
        XCTAssertEqual(ReaderMetrics.steppedFontSize(range.upperBound + 10, bigger: false), range.upperBound)
        XCTAssertEqual(ReaderMetrics.steppedFontSize(4, bigger: true), range.lowerBound)
    }

    /// A slider-set size between points lands on the next whole point.
    func test_fractionalSizeSnapsToTheNextWholePoint() {
        XCTAssertEqual(ReaderMetrics.steppedFontSize(18.4, bigger: true), 19)
        XCTAssertEqual(ReaderMetrics.steppedFontSize(18.4, bigger: false), 18)
    }

    func test_invalidStoredSizeStepsFromTheDefault() {
        XCTAssertEqual(ReaderMetrics.steppedFontSize(.nan, bigger: true), ReaderMetrics.defaultFontSize + 1)
    }
}


/// The reader follows the system text size and Bold Text (#174).
final class ReaderSystemTextTests: XCTestCase {
    /// Mac Catalyst has no Dynamic Type sizes: UIFontMetrics returns body
    /// text unscaled whatever the category, so the reader stays at 18 pt there.
    private func skipOnMac() throws {
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("Mac Catalyst doesn't scale text by content size category")
        #endif
    }

    private func size(_ category: UIContentSizeCategory) -> Double {
        ReaderMetrics.systemFontSize(scaledBy: UIFontMetrics(forTextStyle: .body),
                                     traits: UITraitCollection(preferredContentSizeCategory: category))
    }

    func test_standardTextSize_readsAtTheDefault() {
        XCTAssertEqual(size(.large), ReaderMetrics.defaultFontSize)
    }

    func test_followsDynamicType_inWholePoints() throws {
        try skipOnMac()
        let sizes = [UIContentSizeCategory.extraSmall, .medium, .large, .extraLarge, .extraExtraExtraLarge,
                     .accessibilityMedium, .accessibilityExtraExtraExtraLarge].map(size)
        XCTAssertEqual(sizes, sizes.sorted(), "bigger system text, bigger story text")
        for s in sizes {
            XCTAssertEqual(s, s.rounded())
            XCTAssertTrue(ReaderMetrics.fontSizeRange.contains(s), "\(s) pt is outside the slider's range")
        }
        XCTAssertLessThan(size(.extraSmall), ReaderMetrics.defaultFontSize)
    }

    /// The accessibility sizes carry past the old 30 pt ceiling.
    func test_largestAccessibilitySize_goesWellPastThirtyPoints() throws {
        try skipOnMac()
        XCTAssertGreaterThanOrEqual(size(.accessibilityExtraExtraExtraLarge), 48)
    }

    func test_presetsSitInsideTheRange() {
        for preset in ReaderMetrics.fontSizePresets {
            XCTAssertTrue(ReaderMetrics.fontSizeRange.contains(preset.value), preset.name)
        }
        XCTAssertEqual(ReaderMetrics.fontSizePresets.last?.value, ReaderMetrics.fontSizeRange.upperBound)
    }

    func test_systemBoldText_turnsStoryTextBold() {
        XCTAssertFalse(ReaderMetrics.drawsBold(false, legibilityWeight: .regular))
        XCTAssertFalse(ReaderMetrics.drawsBold(false, legibilityWeight: nil))
        XCTAssertTrue(ReaderMetrics.drawsBold(false, legibilityWeight: .bold))
        XCTAssertTrue(ReaderMetrics.drawsBold(true, legibilityWeight: .regular))
    }
}
