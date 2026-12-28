import SwiftUI

/// An app-wide alert that shows in one window only (RM-041): with two or more
/// windows open, the first active window to see it takes it until it's gone.
/// `NotificationsOffPrompt` does the same for its own prompt.
@MainActor @Observable
final class OneWindowClaim {
    private(set) var holder: UUID?

    func shows(in window: UUID) -> Bool { holder == window }

    /// Called by every window while the alert is up or goes: an active window
    /// takes it if no window has; when it's gone, no window holds it.
    func update(isUp: Bool, window: UUID, isActive: Bool) {
        if !isUp {
            holder = nil
        } else if holder == nil, isActive {
            holder = window
        }
    }

    /// The holding window closed: the next active window takes it.
    func leave(_ window: UUID) {
        if holder == window { holder = nil }
    }
}

extension View {
    /// Keeps `claim` on one active window while `isUp`; pass the same `window`
    /// to the alert's `isPresented` through `claim.shows(in:)`.
    func claimsOneWindow(_ claim: OneWindowClaim, isUp: Bool, window: UUID) -> some View {
        modifier(OneWindowClaimModifier(claim: claim, isUp: isUp, window: window))
    }
}

private struct OneWindowClaimModifier: ViewModifier {
    let claim: OneWindowClaim
    let isUp: Bool
    let window: UUID
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: isUp, initial: true) { update() }
            .onChange(of: scenePhase) { update() }
            .onChange(of: claim.holder) { update() }
            .onDisappear { claim.leave(window) }
    }

    private func update() {
        claim.update(isUp: isUp, window: window, isActive: scenePhase == .active)
    }
}
