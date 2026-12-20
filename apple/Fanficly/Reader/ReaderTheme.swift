import SwiftUI

enum ReaderTheme: String, CaseIterable, Identifiable {
    case system, light, sepia, dark, oledBlack, dracula

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:    "Match System"
        case .light:     "Light"
        case .sepia:     "Sepia"
        case .dark:      "Dark"
        case .oledBlack: "OLED Black"
        case .dracula:   "Dracula Navy"
        }
    }

    func background(for scheme: ColorScheme) -> Color {
        switch self {
        case .system:    Color(.systemBackground)
        case .light:     Color(red: 0.99, green: 0.99, blue: 0.97)
        case .sepia:     Color(red: 0.97, green: 0.93, blue: 0.85)
        case .dark:      Color(red: 0.12, green: 0.12, blue: 0.13)
        case .oledBlack: Color.black
        case .dracula:   Color(red: 0.157, green: 0.165, blue: 0.212)
        }
    }

    func foreground(for scheme: ColorScheme) -> Color {
        switch self {
        case .system:    Color(.label)
        case .light:     Color(red: 0.08, green: 0.08, blue: 0.10)
        case .sepia:     Color(red: 0.30, green: 0.20, blue: 0.10)
        case .dark:      Color(red: 0.92, green: 0.92, blue: 0.90)
        case .oledBlack: Color(red: 0.88, green: 0.88, blue: 0.85)
        case .dracula:   Color(red: 0.973, green: 0.973, blue: 0.949)
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system:                          nil
        case .light, .sepia:                   .light
        case .dark, .oledBlack, .dracula:      .dark
        }
    }
}

/// Numeric reader metrics adjusted by sliders in Settings. Stored as raw
/// point values in @AppStorage so they can vary continuously.
enum ReaderMetrics {
    /// The reading column: `widthPercent` of the container, capped at
    /// `maxLineLengthEm` (~80 characters) when `limitLineLength`. The phone
    /// profile sets it: its width was tuned on a ~400pt screen, and the same
    /// percentage stretches lines unreadably across a wide phone layout — a
    /// Pro Max in landscape, or iPhone Duo's 7.6" inner display, which stays
    /// the phone idiom (and phone settings) while unfolded.
    /// Whole points: SwiftUI lays text out in a pixel-snapped frame while
    /// page-by-page measures it at the width given, and at a fractional width
    /// the two broke lines differently when a word only just fit, so pages
    /// were cut a line early and left up to two lines blank.
    /// However wide the Margins setting, `minimumGutter` stays clear on each
    /// side: at Full (100%) the text touched the screen's edges.
    /// `gutters` is how many sides keep it: a page of a two-page spread keeps
    /// it only on its outer side, since the spread's gutter is already blank
    /// room between the pages.
    static func textColumnWidth(containerWidth: CGFloat, widthPercent: Double,
                                fontSize: Double, limitLineLength: Bool, gutters: Int = 2) -> CGFloat {
        let room = max(0, containerWidth - CGFloat(gutters) * minimumGutter)
        let column = min(containerWidth * CGFloat(widthPercent / 100.0), room)
        guard limitLineLength else { return floor(column) }
        return floor(min(column, CGFloat(fontSize * maxLineLengthEm)))
    }

    /// The least room between the text and the screen's edge, or the side
    /// column of status bar and toolbar strip on iPhone Duo.
    static let minimumGutter: CGFloat = 16

    /// Where the text column sits in a page `containerWidth` wide whose
    /// sides are covered by `reservedLeading` / `reservedTrailing` points of
    /// iPhone Duo's side column (the page runs under it, see
    /// RunUnderSideColumn; the text must not). The text gets the Margins
    /// share of the page beside the column, centred there, so every Margins
    /// setting still changes it. Centred on the whole screen instead, both
    /// margins had to clear the 84 pt column: 100 pt each side, the same
    /// width for every setting from 60% up.
    /// `leading` is the space before the text.
    ///
    /// `gutterSide` is the side of a two-page spread's page that faces the
    /// other page. The spread's gutter (56 pt at least, on iPhone Duo's fold)
    /// is blank room already, so the text keeps `minimumGutter` only on the
    /// outer side: still centred while that fits, and at Full (100%) running
    /// up to the gutter. Keeping it on both sides too put 88 pt between the
    /// pages' text at Full.
    static func textColumnPlacement(containerWidth: CGFloat, widthPercent: Double, fontSize: Double,
                                    limitLineLength: Bool, reservedLeading: CGFloat = 0,
                                    reservedTrailing: CGFloat = 0,
                                    gutterSide: HorizontalEdge? = nil) -> (leading: CGFloat, width: CGFloat) {
        let free = max(0, containerWidth - reservedLeading - reservedTrailing)
        let width = textColumnWidth(containerWidth: free, widthPercent: widthPercent,
                                    fontSize: fontSize, limitLineLength: limitLineLength,
                                    gutters: gutterSide == nil ? 2 : 1)
        let centred = (free - width) / 2
        let leading: CGFloat
        switch gutterSide {
        case nil:       leading = centred
        case .trailing: leading = max(centred, min(minimumGutter, free - width))
        case .leading:  leading = max(0, min(centred, free - width - minimumGutter))
        }
        return (reservedLeading + leading, width)
    }

    /// Where full screen puts a text column `width` wide on iPhone Duo: as
    /// near the middle of the whole page as it can be while it stays
    /// `minimumGutter` clear of the side column (`reservedLeading` /
    /// `reservedTrailing`). With the controls hidden the toolbar strip is
    /// gone, but the window still reports its column (the unfolded Duo in
    /// Xcode 27.1's simulator), and the folded Duo's camera sits in it, so
    /// the text can't simply take the column's room. Centred beside the
    /// column as with the controls up, the unfolded Duo's text sat 114 pt
    /// from the left edge and 197 pt from the right once the strip had gone;
    /// a capped column (40 em) is narrow enough to sit in the middle, clear
    /// of the column. The width is the one placed with the controls up, so
    /// nothing reflows or re-paginates.
    static func centredPlacement(width: CGFloat, containerWidth: CGFloat, reservedLeading: CGFloat = 0,
                                 reservedTrailing: CGFloat = 0) -> (leading: CGFloat, width: CGFloat) {
        let lowest = reservedLeading + minimumGutter
        let highest = max(lowest, containerWidth - reservedTrailing - minimumGutter - width)
        return (min(max((containerWidth - width) / 2, lowest), highest), width)
    }

    static let maxLineLengthEm: Double = 40

    /// The reader's size at the standard system text size. A device that
    /// hasn't picked a size reads at `systemFontSize`, this scaled by Dynamic Type.
    static let defaultFontSize: Double = 18
    /// Up to 60 pt so the accessibility text sizes (body text up to ~53 pt)
    /// carry into the reader (#174); page-by-page measures any size.
    static let fontSizeRange: ClosedRange<Double> = 12...60
    static let fontSizeStep: Double = 1

    /// The text size a device that hasn't picked one reads at, and the
    /// Default profile's: `defaultFontSize` scaled as Dynamic Type scales body
    /// text (18 pt at the standard size, 56 pt at the largest accessibility
    /// size), in whole points and kept in `fontSizeRange` (#174).
    static var systemFontSize: Double {
        systemFontSize(scaledBy: UIFontMetrics(forTextStyle: .body), traits: nil)
    }

    /// `systemFontSize` for a given text size (`traits` nil: the app's own).
    static func systemFontSize(scaledBy metrics: UIFontMetrics, traits: UITraitCollection?) -> Double {
        let scaled = Double(metrics.scaledValue(for: CGFloat(defaultFontSize), compatibleWith: traits))
        guard scaled.isFinite else { return defaultFontSize }
        return min(fontSizeRange.upperBound, max(fontSizeRange.lowerBound, scaled.rounded()))
    }

    /// ⌘+ / ⌘− (Reader → Bigger / Smaller Text): one point bigger or smaller,
    /// snapped to whole points and kept in `fontSizeRange`. A size the slider
    /// left between points (18.4) steps to the next whole point (19 or 18).
    static func steppedFontSize(_ size: Double, bigger: Bool) -> Double {
        let current = size.isFinite ? size : defaultFontSize
        let next = bigger ? (current + fontSizeStep).rounded(.down) : (current - fontSizeStep).rounded(.up)
        return min(fontSizeRange.upperBound, max(fontSizeRange.lowerBound, next))
    }

    /// Whether story text is drawn bold: the reader's own Bold text setting,
    /// or the system's Bold Text (Settings › Accessibility › Display & Text
    /// Size), which a fixed reader font doesn't pick up by itself (#174).
    /// Pagination measures with the same answer, so pages fit what's drawn.
    static func drawsBold(_ boldText: Bool, legibilityWeight: LegibilityWeight?) -> Bool {
        boldText || legibilityWeight == .bold
    }

    static let defaultLineSpacing: Double = 6
    static let lineSpacingRange: ClosedRange<Double> = 0...20

    static let defaultParagraphSpacing: Double = 16
    static let paragraphSpacingRange: ClosedRange<Double> = 2...80

    static let defaultKerning: Double = 0.0
    static let kerningRange: ClosedRange<Double> = -0.5...3.0

    // Named presets for the reader's quick (Aa) menu. The Settings screen
    // exposes the same values as continuous sliders.
    static let fontSizePresets: [(name: String, value: Double)] = [
        ("Extra Small", 13), ("Small", 15), ("Medium", 18),
        ("Large", 20), ("Extra Large", 23), ("Huge", 27),
        ("Giant", 34), ("Jumbo", 44), ("Maximum", 60),
    ]
    static let lineSpacingPresets: [(name: String, value: Double)] = [
        ("Tight", 2), ("Normal", 6), ("Relaxed", 11), ("Loose", 16),
    ]
    static let paragraphSpacingPresets: [(name: String, value: Double)] = [
        ("Compact", 8), ("Normal", 16), ("Roomy", 26),
        ("Airy", 38), ("Spacious", 56), ("Expansive", 72),
    ]
    static let kerningPresets: [(name: String, value: Double)] = [
        ("Tight", -0.2), ("Standard", 0.0), ("Medium", 0.5), ("Wide", 1.2), ("Extra Wide", 2.2)
    ]

    /// Page-by-page's margin at the top and the bottom of every page, inside
    /// the page area (`reader.pageMarginPt`, per device). 12 pt was the fixed
    /// margin before it became a setting.
    static let defaultPageMargin: Double = 12
    static let pageMarginRange: ClosedRange<Double> = 0...60
    static let pageMarginPresets: [(name: String, value: Double)] = [
        ("Small (6 pt)", 6), ("Standard (12 pt)", 12), ("Medium (24 pt)", 24), ("Large (40 pt)", 40)
    ]
}

/// Page-by-page's two-page spread: on a wide window (iPhone Duo unfolded,
/// iPad in landscape, the Mac) pages pair up side by side like an open book,
/// with the gutter on iPhone Duo's fold. Pure, so it's unit-tested.
enum ReaderSpread {
    /// Narrower windows keep one page: two columns of ~300 pt read cramped.
    static let minimumWidth: CGFloat = 700
    static let minimumAspect: CGFloat = 1.15
    /// The gutter between pages, also used around a fold thinner than this.
    static let minimumGutter: CGFloat = 56
    /// Two-page mode has its own text-width setting (`reader.spreadWidthPercent`):
    /// each page is half the window, where the one-page setting (70% by
    /// default) would leave wide empty margins on every page.
    static let defaultWidthPercent: Double = 88
    static let widthPercentRange: ClosedRange<Double> = 60...100
    static let widthPresets: [(name: String, value: Double)] = [
        ("Narrow (70%)", 70), ("Medium (80%)", 80), ("Wide (88%)", 88), ("Full (100%)", 100),
    ]

    struct Layout: Equatable {
        /// Both pages share this width, so they paginate identically.
        let pageWidth: CGFloat
        /// Leading x of the left page; the right page starts at `gutter.upperBound`.
        let leftX: CGFloat
        let gutter: ClosedRange<CGFloat>
    }

    /// The spread for a container, or nil when it's too narrow for two pages.
    /// `fold` is iPhone Duo's division region (in the container's space); a
    /// vertical one near the middle becomes the gutter, otherwise it's centered.
    static func layout(containerSize: CGSize, fold: CGRect?) -> Layout? {
        let w = containerSize.width
        guard w >= minimumWidth, w >= containerSize.height * minimumAspect else { return nil }
        var center = w / 2
        var gutterWidth = minimumGutter
        if let fold, fold.height > fold.width, fold.midX > w * 0.3, fold.midX < w * 0.7 {
            center = fold.midX
            gutterWidth = max(fold.width, minimumGutter)
        }
        let gutter = (center - gutterWidth / 2)...(center + gutterWidth / 2)
        let pageWidth = floor(min(gutter.lowerBound, w - gutter.upperBound))
        guard pageWidth >= 280 else { return nil }
        return Layout(pageWidth: pageWidth, leftX: gutter.lowerBound - pageWidth, gutter: gutter)
    }

    struct Spread: Identifiable, Equatable {
        let left: ChapterPage
        let right: ChapterPage?
        var id: String { left.id }
        func contains(_ pageId: String) -> Bool { left.id == pageId || right?.id == pageId }
    }

    /// Pairs pages two by two within each chapter, so every chapter opens on
    /// a fresh spread (and the pairing doesn't shift as neighboring chapters
    /// load); a chapter with an odd page count ends on a lone left page. A
    /// page marked `startsSpread` opens a spread too: one a re-pagination kept
    /// in place that pairing would put on the right, so the spread on screen
    /// doesn't swap sides. The page before it then stands alone.
    static func spreads(from pages: [ChapterPage]) -> [Spread] {
        var out: [Spread] = []
        var i = 0
        while i < pages.count {
            let left = pages[i]
            let next = i + 1 < pages.count ? pages[i + 1] : nil
            if let next, next.chapterIndex == left.chapterIndex, !next.startsSpread {
                out.append(Spread(left: left, right: next))
                i += 2
            } else {
                out.append(Spread(left: left, right: nil))
                i += 1
            }
        }
        return out
    }
}

/// The height page-by-page measures its pages for: the page area on screen,
/// with the reader controls (nav bar, page footer, narration bar) showing or
/// not, so pages always fill it. Re-paginating keeps the page on screen in
/// place (see PageStart): showing or hiding the controls takes lines off the
/// foot of the page or adds them there.
///
/// Pages shrink as soon as the area does, so text never runs under the
/// controls, but grow only once it has held still (`settle`): the area is
/// briefly smaller now and then (a navigation transition, a keyboard inset),
/// and growing at every in-between size would re-paginate for nothing. Pure,
/// so it's unit-tested.
struct PageAreaTracker {
    /// The height pages are measured for (0 = nothing seen yet).
    private(set) var pageHeight: CGFloat = 0
    /// The page area with the controls up at this window size (0 = not seen
    /// yet). One page or two is decided on it: full screen's extra height
    /// makes the area squarer, and on an iPad in landscape beside the sidebar
    /// that turned the two-page spread into one page.
    private(set) var controlsUpHeight: CGFloat = 0

    /// The height to decide one page or two on (see `controlsUpHeight`).
    var spreadDecisionHeight: CGFloat { controlsUpHeight > 0 ? controlsUpHeight : pageHeight }

    /// A new window size (rotation, a split-view resize, iPhone Duo pinning a
    /// video above the app): start over from the area on screen.
    mutating func reset(to area: CGFloat, controlsUp: Bool) {
        pageHeight = area
        controlsUpHeight = controlsUp ? area : 0
    }

    /// A new width in the same window with the controls hidden (the sidebar
    /// closing for full screen): start over from the area, keeping the
    /// controls-up height, so the height one page or two is decided on stays.
    mutating func newWidth(_ area: CGFloat) {
        pageHeight = area
    }

    /// The page area changed: shrink at once, so text never runs under the controls.
    mutating func observe(_ area: CGFloat, controlsUp: Bool) {
        if controlsUp { controlsUpHeight = area }
        if area < pageHeight - 1 { pageHeight = area }
    }

    /// The page area has held still at `area`: grow to fill it.
    mutating func settle(_ area: CGFloat) {
        if area > pageHeight + 1 { pageHeight = area }
    }
}

enum ReaderFontFamily: String, CaseIterable, Identifiable {
    case newYork  = "newYork"
    case serif    = "serif"
    case sans     = "sans"
    case rounded  = "rounded"
    case mono     = "mono"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .newYork: "New York"
        case .serif:   "System Serif"
        case .sans:    "System Sans"
        case .rounded: "Rounded"
        case .mono:    "Monospaced"
        }
    }

    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch self {
        case .newYork:
            if let custom = UIFont(name: "NewYorkLarge-Regular", size: size)
                ?? UIFont(name: "NewYork-Regular", size: size) {
                return Font(custom)
            }
            return .system(size: size, weight: weight, design: .serif)
        case .serif:   return .system(size: size, weight: weight, design: .serif)
        case .sans:    return .system(size: size, weight: weight, design: .default)
        case .rounded: return .system(size: size, weight: weight, design: .rounded)
        case .mono:    return .system(size: size, weight: weight, design: .monospaced)
        }
    }

    func uiFont(size: CGFloat) -> UIFont {
        switch self {
        case .newYork:
            if let custom = UIFont(name: "NewYorkLarge-Regular", size: size)
                ?? UIFont(name: "NewYork-Regular", size: size) {
                return custom
            }
            if let descriptor = UIFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: descriptor, size: size)
            }
            return .systemFont(ofSize: size)
        case .serif:
            if let descriptor = UIFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: descriptor, size: size)
            }
            return .systemFont(ofSize: size)
        case .sans:
            return .systemFont(ofSize: size)
        case .rounded:
            if let descriptor = UIFont.systemFont(ofSize: size).fontDescriptor.withDesign(.rounded) {
                return UIFont(descriptor: descriptor, size: size)
            }
            return .systemFont(ofSize: size)
        case .mono:
            return .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
}

enum ReaderWidth: String, CaseIterable, Identifiable {
    case narrow, medium, wide, full

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .narrow: "Narrow"
        case .medium: "Medium"
        case .wide:   "Wide"
        case .full:   "Full"
        }
    }

    /// Horizontal padding around the text column. Applied to the
    /// scroll content so that the text actually narrows on any device.
    var horizontalPadding: CGFloat {
        switch self {
        case .narrow: 44
        case .medium: 24
        case .wide:   12
        case .full:   2
        }
    }

    /// Maximum text-column width on large screens (iPad/landscape).
    /// Returns nil for `.full`, letting it stretch edge-to-edge.
    var maxColumnWidth: CGFloat? {
        switch self {
        case .narrow: 540
        case .medium: 720
        case .wide:   900
        case .full:   nil
        }
    }
}


enum ReadingMode: String, CaseIterable, Identifiable {
    case continuous, paginated, pageByPage

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .continuous: "Continuous scroll"
        case .paginated:  "Swipe by chapter"
        case .pageByPage: "Page-by-page"
        }
    }
    var symbol: String {
        switch self {
        case .continuous: "arrow.down"
        case .paginated:  "rectangle.split.3x1"
        case .pageByPage: "book.closed"
        }
    }
}
