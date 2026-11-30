import SwiftUI
import UIKit

/// Keeps the reader's page where it was while its controls are hidden: a tap
/// shows or hides the controls over a page that doesn't slide about.
///
/// Hiding the controls also hides the status bar, and on iPhone Duo empties
/// the toolbar strip on the side. Either can hand the reader a slightly
/// different area (the bar moving up on an iPad, the strip's width coming
/// back), which would shift the text and re-paginate it. So while `hidden`,
/// the content is laid out in the frame it had with the controls up, at the
/// same place on screen. It lets go when the reader's own window changes size
/// (rotation, a fold or unfold, a split-view or Mac window resize) or `layout`
/// changes (the narration bar coming or going), and the content lays out for
/// the new area.
///
/// With `sidebarClosed` (RootView closes the split view's sidebar for full
/// screen, as Apple Books shows only the page), the held frame takes the
/// wider area's x and width from the next layout, keeping its top and height,
/// so the page widens into the sidebar's room instead of staying beside an
/// empty band. Showing the controls goes back to the controls-up frame.
///
/// With `fillsTop` (page-by-page), hidden controls give the page their room at
/// the top: the held frame reaches up to where the status bar ends with the
/// controls up (`minimumTop` at least), so the empty navigation bar's band
/// fills with text instead of staying a blank margin. It's worked out from the
/// controls-up frame and window, never from the live area, so the status bar
/// going doesn't move it. Page-by-page measures its pages for the taller area
/// and re-paginates keeping the page's first words (PageAreaTracker).
///
/// With `fillsSideColumn` (page-by-page's two-page spread), hidden controls
/// give the page iPhone Duo's side column too: the status bar and toolbar
/// strip down one side, a safe-area inset the spread keeps clear of with
/// them up (RunUnderSideColumn only runs one page under it). The held frame
/// reaches over the column to the window's edge, so the open book is laid out
/// on the whole display, its pages as wide as the fold allows, instead of
/// leaving the column's band blank on one side and the same band on the
/// other (the pages are centred on the fold). The page area changes width
/// with the controls the way it does when the sidebar closes.
///
/// Showing the controls brings the status bar back a layout pass or two after
/// `hidden` turns false, so the hold lasts until the area is the controls-up
/// one again (or `releaseTimeout` passes), or the page would slide.
struct HoldStillWhileHidden: ViewModifier {
    let hidden: Bool
    /// What else shapes the area: the hold lets go when it changes.
    let layout: AnyHashable
    /// Whether the content takes the controls' room at the top while they're
    /// hidden (see above).
    var fillsTop: Bool = false
    /// Whether RootView closed the sidebar for full screen (see above).
    var sidebarClosed: Bool = false
    /// Whether the content takes iPhone Duo's side column while the controls
    /// are hidden (see above).
    var fillsSideColumn: Bool = false

    @State private var window = HostWindow()
    /// The content's frame (global) with the controls up, and what it was
    /// measured with.
    @State private var shown: Snapshot?
    /// True from showing the controls until the area is back to `shown`.
    @State private var releasing = false
    /// The latest show's release, so an older timeout can't end it early.
    @State private var releaseID = UUID()
    /// The x and width the sidebar's closing gave the held frame.
    @State private var widened: (x: CGFloat, width: CGFloat)?

    private struct Snapshot: Equatable {
        var frame: CGRect
        var window: CGSize
        var layout: AnyHashable
        /// The window's top safe area with the controls up: where the status
        /// bar (or the sensor housing) ends.
        var windowTop: CGFloat
        /// The window's side safe areas with the controls up, and whether its
        /// height is compact (RunUnderSideColumn.columnEdges reads iPhone
        /// Duo's side column from these).
        var windowLeft: CGFloat = 0
        var windowRight: CGFloat = 0
        var compactHeight = false
    }

    static let releaseTimeout: Duration = .milliseconds(500)

    /// The least a closing sidebar widens the area: a split view's sidebar
    /// is 320 pt, 160 at the smallest interface zoom. Hiding the controls
    /// moves it far less (a landscape iPhone's sensor housing, iPhone Duo's
    /// toolbar strip).
    static let sidebarMinimumWidth: CGFloat = 120

    /// The least room a filled top keeps above the page (the page adds its
    /// own margin) where the window reports no top safe area: an iPhone in
    /// landscape, a window with no status bar.
    static let minimumTop: CGFloat = 16

    func body(content: Content) -> some View {
        GeometryReader { geo in
            let live = geo.frame(in: .global)
            let held = heldFrame(window: window.size)
            let _ = (window.lastLive = live)
            content
                .frame(width: held?.width ?? geo.size.width, height: held?.height ?? geo.size.height)
                .offset(x: held.map { $0.minX - live.minX } ?? 0,
                        y: held.map { $0.minY - live.minY } ?? 0)
                .background(HostWindowFinder(window: window))
                .onChange(of: live, initial: true) { _, frame in
                    // Same window, wider by a sidebar: it closed. (A new
                    // window size is a rotation or a fold, recorded below.)
                    // RootView also flags a sidebar that wasn't showing (an
                    // iPhone in landscape), where the area only moves by the
                    // controls' own nudges, which stay held.
                    if hidden, sidebarClosed, widened == nil, let shown,
                       abs(shown.window.width - window.size.width) < 1,
                       abs(shown.window.height - window.size.height) < 1,
                       frame.width - shown.frame.width >= Self.sidebarMinimumWidth {
                        widened = (frame.minX, frame.width)
                        return
                    }
                    if releasing, let shown, !Self.same(frame, shown.frame) { return }
                    releasing = false
                    if !hidden {
                        record(frame)
                    } else if let shown, abs(shown.window.width - window.size.width) >= 1
                                || abs(shown.window.height - window.size.height) >= 1 {
                        // The window changed size with the controls hidden (a
                        // rotation, a fold): hold the new area, so the top
                        // still fills (fillsTop) rather than leaving the band.
                        record(frame)
                    }
                }
                .onChange(of: sidebarClosed) { _, closed in
                    if !closed { widened = nil }
                }
                .onChange(of: hidden) { _, isHidden in
                    if !isHidden { widened = nil }
                    guard !isHidden else {
                        if releasing {
                            // Hidden again before the area settled back (it
                            // may never have, after a rotation): what's on
                            // screen now is the controls-up frame.
                            releasing = false
                            record(live)
                        } else if shown?.window == .zero {
                            // The window wasn't found yet when the
                            // controls-up frame was recorded.
                            shown?.window = window.size
                            shown?.windowTop = window.safeTop
                            shown?.windowLeft = window.safeLeft
                            shown?.windowRight = window.safeRight
                            shown?.compactHeight = window.compactHeight
                        }
                        return
                    }
                    releasing = true
                    let release = UUID()
                    releaseID = release
                    Task { @MainActor in
                        try? await Task.sleep(for: Self.releaseTimeout)
                        guard releasing, releaseID == release else { return }
                        releasing = false
                        record(window.lastLive)
                    }
                }
                .onChange(of: layout) { _, _ in
                    if !hidden { record(live) }
                }
        }
    }

    /// Where to lay the content out instead of where the area is now, if anywhere.
    private func heldFrame(window size: CGSize) -> CGRect? {
        guard hidden || releasing, let shown, shown.frame.width > 0, shown.frame.height > 0,
              shown.layout == layout,
              abs(size.width - shown.window.width) < 1, abs(size.height - shown.window.height) < 1
        else { return nil }
        var frame = shown.frame
        if hidden, let widened {
            frame.origin.x = widened.x
            frame.size.width = widened.width
        }
        guard hidden else { return frame }
        if fillsSideColumn {
            frame = Self.filledSides(frame, window: shown.window, left: shown.windowLeft, right: shown.windowRight,
                                     isPhone: UIDevice.current.userInterfaceIdiom == .phone,
                                     compactHeight: shown.compactHeight)
        }
        guard fillsTop else { return frame }
        return Self.filledTop(frame, windowTop: shown.windowTop)
    }

    /// `frame` widened over iPhone Duo's side column to the window's edge,
    /// on a side where it stops at the column (`left`/`right` are the
    /// window's side safe areas with the controls up). Any other inset (an
    /// iPhone's sensor housing in landscape, a sidebar) stays.
    nonisolated static func filledSides(_ frame: CGRect, window: CGSize, left: CGFloat, right: CGFloat,
                            isPhone: Bool, compactHeight: Bool) -> CGRect {
        let edges = RunUnderSideColumn.columnEdges(EdgeInsets(top: 0, leading: left, bottom: 0, trailing: right),
                                                   isPhone: isPhone, compactHeight: compactHeight)
        var minX = frame.minX
        var maxX = frame.maxX
        if edges.contains(.leading), abs(minX - left) < 1 { minX = 0 }
        if edges.contains(.trailing), abs(maxX - (window.width - right)) < 1 { maxX = window.width }
        return CGRect(x: minX, y: frame.minY, width: maxX - minX, height: frame.height)
    }

    /// `frame` grown upward to `windowTop` (`minimumTop` at least) when it
    /// starts below that: the room the hidden controls leave at the top.
    static func filledTop(_ frame: CGRect, windowTop: CGFloat) -> CGRect {
        let top = min(frame.minY, max(windowTop, minimumTop))
        return CGRect(x: frame.minX, y: top, width: frame.width, height: frame.maxY - top)
    }

    private func record(_ frame: CGRect) {
        widened = nil
        shown = Snapshot(frame: frame, window: window.size, layout: layout, windowTop: window.safeTop,
                         windowLeft: window.safeLeft, windowRight: window.safeRight,
                         compactHeight: window.compactHeight)
    }

    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1
            && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
    }
}

/// The window the reader is in: not the key window, which on an iPad in
/// Split View or with two Fanficly windows can be another one.
@MainActor final class HostWindow {
    weak var window: UIWindow?
    /// The area's frame at the last layout, for when the release times out.
    var lastLive: CGRect = .zero
    var size: CGSize { window?.bounds.size ?? .zero }
    /// The window's top safe area (the status bar's or sensor housing's).
    var safeTop: CGFloat { window?.safeAreaInsets.top ?? 0 }
    /// The window's side safe areas (iPhone Duo's side column, a landscape
    /// iPhone's sensor housing).
    var safeLeft: CGFloat { window?.safeAreaInsets.left ?? 0 }
    var safeRight: CGFloat { window?.safeAreaInsets.right ?? 0 }
    var compactHeight: Bool { window?.traitCollection.verticalSizeClass == .compact }
}

private struct HostWindowFinder: UIViewRepresentable {
    let window: HostWindow

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.host = window
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: FinderView, context: Context) {
        uiView.host = window
        window.window = uiView.window
    }

    final class FinderView: UIView {
        var host: HostWindow?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            host?.window = window
        }
    }
}
