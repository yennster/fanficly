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
/// (rotation, a fold or unfold, a split-view or Mac window resize), the area
/// turns between portrait and landscape (`turned`: the folded Duo's window
/// keeps its size through a turn), or `layout`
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
/// With `fillsBottom` (page-by-page with Page number in full screen off),
/// the page footer goes too while the controls are hidden, and the held frame
/// reaches down to where the area now ends (`filledBottom`), so the text runs
/// to the bottom of the screen instead of stopping above an empty band. It
/// follows the live area's foot, which nothing but the footer moves.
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
    /// Whether the content takes the page footer's room at the bottom while
    /// the controls are hidden (see above).
    var fillsBottom: Bool = false
    /// Whether RootView closed the sidebar for full screen (see above).
    var sidebarClosed: Bool = false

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
    /// The window changed size (or turned) with the controls hidden: the
    /// held frame follows the area until they're shown again. A turn lays
    /// out through half-turned frames first (on the folded Duo, landscape's
    /// x with portrait's size), and holding the first one kept the page the
    /// wrong size, its text under the camera.
    @State private var resizedWhileHidden = false

    private struct Snapshot: Equatable {
        var frame: CGRect
        var window: CGSize
        var layout: AnyHashable
        /// The window's top safe area with the controls up: where the status
        /// bar (or the sensor housing) ends.
        var windowTop: CGFloat
        /// Whether the interface was in landscape (nil: unknown).
        var landscape: Bool?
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
            let held = heldFrame(window: window.size, live: live)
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
                    // With fillsBottom, a frame recorded while hidden (a
                    // rotation) ends lower than the area with the footer
                    // back, so only its top and sides must match.
                    if releasing, let shown,
                       !Self.same(frame, shown.frame, ignoringHeight: fillsBottom) { return }
                    releasing = false
                    if !hidden {
                        record(frame)
                    } else if resizedWhileHidden {
                        record(frame)
                    } else if let shown, abs(shown.window.width - window.size.width) >= 1
                                || abs(shown.window.height - window.size.height) >= 1
                                || Self.turned(window.isLandscape, from: shown.landscape) {
                        // The window changed size with the controls hidden (a
                        // rotation, a fold): hold the new area, so the top
                        // still fills (fillsTop) rather than leaving the band,
                        // and keep following it while the turn settles.
                        resizedWhileHidden = true
                        record(frame)
                    }
                }
                .onChange(of: sidebarClosed) { _, closed in
                    if !closed { widened = nil }
                }
                .onChange(of: hidden) { _, isHidden in
                    resizedWhileHidden = false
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
                            shown?.landscape = window.isLandscape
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
    private func heldFrame(window size: CGSize, live: CGRect) -> CGRect? {
        guard hidden || releasing, let shown, shown.frame.width > 0, shown.frame.height > 0,
              shown.layout == layout,
              abs(size.width - shown.window.width) < 1, abs(size.height - shown.window.height) < 1,
              !Self.turned(window.isLandscape, from: shown.landscape)
        else { return nil }
        var frame = shown.frame
        if hidden, let widened {
            frame.origin.x = widened.x
            frame.size.width = widened.width
        }
        guard hidden else { return frame }
        if fillsBottom { frame = Self.filledBottom(frame, liveBottom: live.maxY) }
        guard fillsTop else { return frame }
        return Self.filledTop(frame, windowTop: shown.windowTop)
    }

    /// Whether the interface turned between portrait and landscape since the
    /// controls-up frame was recorded. The folded iPhone Duo's window kept its
    /// size through a turn, so the size check alone held the portrait page in
    /// landscape (and the other way round), its text under the outer
    /// display's camera. Unknown on either side counts as not turned.
    nonisolated static func turned(_ now: Bool?, from recorded: Bool?) -> Bool {
        guard let now, let recorded else { return false }
        return now != recorded
    }

    /// `frame` grown downward to `liveBottom` when the area now reaches lower:
    /// the room the page footer leaves at the bottom. Never shorter.
    static func filledBottom(_ frame: CGRect, liveBottom: CGFloat) -> CGRect {
        guard liveBottom > frame.maxY else { return frame }
        return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: liveBottom - frame.minY)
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
                         landscape: window.isLandscape)
    }

    private static func same(_ a: CGRect, _ b: CGRect, ignoringHeight: Bool = false) -> Bool {
        abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1
            && abs(a.width - b.width) < 1 && (ignoringHeight || abs(a.height - b.height) < 1)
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
    /// Whether the window's interface is in landscape; nil where it has no
    /// orientation (the Mac) or no window yet.
    var isLandscape: Bool? {
        guard let orientation = window?.windowScene?.effectiveGeometry.interfaceOrientation,
              orientation != .unknown else { return nil }
        return orientation.isLandscape
    }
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
