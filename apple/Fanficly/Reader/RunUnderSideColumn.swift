import SwiftUI
import UIKit

/// Lays the reader out under iPhone Duo's side column, as Apple Books does.
/// There the status bar and the toolbar strip sit in a column on one side of
/// the screen, which comes in as a safe-area inset on that side only. Kept
/// clear, it was blank beside the page (and stayed blank in full screen,
/// since the page holds still); Books runs its page under it and lets the
/// controls float over the page's margin. The text itself stays clear of
/// the column (`SideColumn`'s widths, see ReaderMetrics.textColumnPlacement):
/// run under it, the clock and the strip covered the ends of lines.
///
/// Only on the phone idiom (the Duo is one on both displays) at a regular
/// height, and only a side whose inset the other side doesn't match. An
/// iPhone in landscape (a compact height) keeps the insets around its sensor
/// housing, which needn't match on both sides. A sidebar's inset is wider
/// than any strip and is kept too. The unfolded Duo's open book runs under
/// it as well: its pages are placed around the fold on the whole display,
/// and each page's text keeps the column's width on its outer side
/// (ReaderView.spreadTextColumn), except in full screen where the window no
/// longer reports the column (the folded Duo's still does: its camera is in
/// it). Kept clear, the spread sat beside the column, centred on the fold, so
/// the same blank band showed on the other side too, controls hidden or not. The paging scroll
/// view needs PagingInsetsOff there too, or the spread came out a column's
/// width to the left.
struct RunUnderSideColumn: ViewModifier {
    /// The controls are hidden: hiding the status bar may take the column's
    /// inset away, so the page keeps running under it until they're back, or
    /// for one layout pass on showing them the page would narrow.
    let controlsHidden: Bool
    /// The sides run under, and how wide the column is there. Views inside
    /// that lay out their own content by the safe area (the bottom bars)
    /// ignore those sides too, or they'd keep the column clear inside the
    /// wider frame. The pages' paging scroll view is UIKit and needs
    /// PagingInsetsOff.
    @Binding var column: SideColumn
    /// What the window reports on the column's sides right now, controls
    /// hidden or not. On the folded Duo the column's inset stays with the
    /// status bar hidden, because the camera sits in it (37 pt across, 29 pt
    /// from the top and side of the outer display), so full screen's text
    /// keeps clear of it (ReaderView.pageTextColumn).
    @Binding var reported: SideColumn

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Wider than this, a side inset isn't the Duo's column.
    nonisolated static let maxColumnWidth: CGFloat = 100

    func body(content: Content) -> some View {
        content
            .ignoresSafeArea(.container, edges: column.edges)
            // Measured around the content, which reports its insets the same
            // whether or not it runs into them.
            .background {
                GeometryReader { geo in
                    let insets = geo.safeAreaInsets
                    let compactHeight = verticalSizeClass == .compact
                    let edges = Self.columnEdges(insets, isPhone: Self.isPhone, compactHeight: compactHeight)
                    let measured = SideColumn(edges: edges,
                                              leading: edges.contains(.leading) ? ceil(insets.leading) : 0,
                                              trailing: edges.contains(.trailing) ? ceil(insets.trailing) : 0)
                    Color.clear
                        .onChange(of: measured, initial: true) { _, value in
                            reported = value
                            if Self.applies(value, controlsHidden: controlsHidden, compactHeight: compactHeight) {
                                column = value
                            }
                        }
                }
            }
    }

    /// Whether a new measurement replaces the column. With the controls
    /// hidden, an empty one is held off (hiding the status bar may take the
    /// inset away, and the page would narrow for a layout pass), except at a
    /// compact height: a phone turned to landscape keeps its insets, and a
    /// column held there ran the page footer and text under the folded Duo's
    /// camera.
    nonisolated static func applies(_ measured: SideColumn, controlsHidden: Bool, compactHeight: Bool) -> Bool {
        !controlsHidden || !measured.edges.isEmpty || compactHeight
    }

    private static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    nonisolated static func columnEdges(_ insets: EdgeInsets, isPhone: Bool, compactHeight: Bool) -> Edge.Set {
        guard isPhone, !compactHeight, abs(insets.leading - insets.trailing) >= 1 else { return [] }
        var edges: Edge.Set = []
        if insets.leading >= 1, insets.leading <= maxColumnWidth, insets.leading < insets.trailing || insets.trailing < 1 {
            edges.insert(.leading)
        }
        if insets.trailing >= 1, insets.trailing <= maxColumnWidth, insets.trailing < insets.leading || insets.leading < 1 {
            edges.insert(.trailing)
        }
        return edges
    }
}

/// The sides the reader runs under iPhone Duo's side column on, and the
/// column's width on each (0 on a side it doesn't run under).
struct SideColumn: Equatable {
    var edges: Edge.Set = []
    var leading: CGFloat = 0
    var trailing: CGFloat = 0

    static let empty = SideColumn()

    /// The column page-by-page's text keeps clear of in full screen: none
    /// where the window stops reporting it with the status bar hidden, but
    /// whatever it still reports, which on the folded Duo is the camera's
    /// column. `reported` is the window's latest measurement.
    nonisolated static func whileHidden(_ column: SideColumn, reported: SideColumn) -> SideColumn {
        SideColumn(edges: column.edges,
                   leading: column.edges.contains(.leading) && reported.edges.contains(.leading)
                       ? min(column.leading, reported.leading) : 0,
                   trailing: column.edges.contains(.trailing) && reported.edges.contains(.trailing)
                       ? min(column.trailing, reported.trailing) : 0)
    }
}

/// Turns off the safe-area content inset of the paging scroll view a page
/// sits in, while the reader runs under the Duo's column. The page TabView is
/// UIKit underneath and takes its insets from where it is on screen, not from
/// SwiftUI: under the column it scrolled each page to end at the column's
/// edge, leaving the page a column's width to the left (text from -42 pt).
/// Placed in a page's background, it finds that scroll view among the page's
/// superviews and snaps the scroll back to the page.
struct PagingInsetsOff: UIViewRepresentable {
    let active: Bool

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.isUserInteractionEnabled = false
        view.active = active
        return view
    }

    func updateUIView(_ uiView: FinderView, context: Context) {
        uiView.active = active
        uiView.apply()
    }

    final class FinderView: UIView {
        var active = false
        /// The scroll view's width at the last snap: a new one (a fold or
        /// unfold resizing the pages) is snapped again.
        private var snappedWidth: CGFloat = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            apply()
        }

        func apply() {
            guard active, window != nil else { return }
            var view = superview
            while let current = view {
                if let scroll = current as? UIScrollView, scroll.isPagingEnabled { break }
                view = current.superview
            }
            guard let scroll = view as? UIScrollView else { return }
            let width = scroll.bounds.width
            guard scroll.contentInsetAdjustmentBehavior != .never || abs(width - snappedWidth) >= 1 else { return }
            scroll.contentInsetAdjustmentBehavior = .never
            snappedWidth = width
            Self.snap(scroll)
            // Again once the TabView has placed its page for this size.
            DispatchQueue.main.async { [weak scroll] in
                if let scroll { Self.snap(scroll) }
            }
        }

        private static func snap(_ scroll: UIScrollView) {
            let width = scroll.bounds.width
            guard width > 0, !scroll.isTracking, !scroll.isDecelerating else { return }
            let snapped = (scroll.contentOffset.x / width).rounded() * width
            if abs(snapped - scroll.contentOffset.x) >= 0.5 { scroll.contentOffset.x = snapped }
        }
    }
}

/// Lets swipe by chapter's text run edge to edge in full screen, as
/// continuous scroll's does (`scrollClipDisabled`). Each chapter sits in a
/// page TabView, which is UIKit underneath: its paging scroll view clips the
/// chapters to its frame, inside the safe area, so with the controls hidden
/// the text stopped under a blank band where the bar had been (125 pt on an
/// iPhone 18 Pro Max in portrait) and above the home indicator. While
/// `active` it turns that clipping off and masks the scroll view's container
/// to its own width instead, reaching far above and below it, so the
/// chapters either side still never show beside the page (an iPhone in
/// landscape has bands of safe area at the sides). Placed in a chapter's
/// background, it finds the paging scroll view among its superviews, as
/// PagingInsetsOff does.
struct PagingClipsOff: UIViewRepresentable {
    let active: Bool

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.isUserInteractionEnabled = false
        view.active = active
        return view
    }

    func updateUIView(_ uiView: FinderView, context: Context) {
        uiView.active = active
        uiView.apply(mayRestore: true)
    }

    final class FinderView: UIView {
        var active = false

        // A page coming back on screen may still hold an old `active` (its
        // last update was with the controls up): only updates put the
        // clipping back, or such a page could undo it for every page.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply(mayRestore: false)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            apply(mayRestore: false)
        }

        func apply(mayRestore: Bool) {
            guard window != nil else { return }
            var view = superview
            while let current = view {
                if let scroll = current as? UIScrollView, scroll.isPagingEnabled { break }
                view = current.superview
            }
            guard let scroll = view as? UIScrollView, let container = scroll.superview else { return }
            // Never over a mask that isn't ours.
            guard container.layer.mask == nil || container.layer.mask is BandMask else { return }
            let mask = container.layer.mask as? BandMask
            if active {
                let band = mask ?? BandMask(containerClipped: container.clipsToBounds,
                                            scrollClipped: scroll.clipsToBounds)
                let bounds = container.bounds
                // Three heights tall, from a height above: well past the bars.
                let frame = CGRect(x: bounds.minX, y: bounds.minY - bounds.height,
                                   width: bounds.width, height: bounds.height * 3)
                if band.frame != frame {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    band.frame = frame
                    CATransaction.commit()
                }
                if mask == nil { container.layer.mask = band }
                container.clipsToBounds = false
                scroll.clipsToBounds = false
            } else if mayRestore, let mask {
                container.layer.mask = nil
                container.clipsToBounds = mask.containerClipped
                scroll.clipsToBounds = mask.scrollClipped
            }
        }
    }

    /// The mask: opaque, so everything inside its frame shows. Remembers
    /// whether the container and the scroll view clipped before, to put that
    /// back.
    final class BandMask: CALayer {
        let containerClipped: Bool
        let scrollClipped: Bool

        init(containerClipped: Bool, scrollClipped: Bool) {
            self.containerClipped = containerClipped
            self.scrollClipped = scrollClipped
            super.init()
            backgroundColor = UIColor.black.cgColor
        }

        override init(layer: Any) {
            containerClipped = (layer as? BandMask)?.containerClipped ?? false
            scrollClipped = (layer as? BandMask)?.scrollClipped ?? true
            super.init(layer: layer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not used")
        }
    }
}

extension View {
    /// Sets the reader's text at `placement` (ReaderMetrics.textColumnPlacement)
    /// in a page `containerWidth` wide.
    func textColumn(_ placement: (leading: CGFloat, width: CGFloat), in containerWidth: CGFloat) -> some View {
        frame(maxWidth: placement.width, alignment: .leading)
            .padding(.leading, placement.leading)
            .padding(.trailing, max(0, containerWidth - placement.leading - placement.width))
    }
}
