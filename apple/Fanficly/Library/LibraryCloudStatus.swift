import SwiftUI

struct LibraryCloudRoute: Hashable {}

struct LibraryCloudStatus: View {
    private let cloud = CloudSync.shared

    var body: some View {
        NavigationLink(value: LibraryCloudRoute()) {
            Label {
                Text(title)
            } icon: {
                if cloud.isSyncing || cloud.isSigningIn {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: symbol)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("library.cloudStatus")
        .accessibilityHint(cloud.isSignedIn ? "Opens Fanficly Cloud settings." : "Opens Fanficly Cloud to sign in.")
        .help(cloud.isSignedIn ? "Fanficly Cloud settings" : "Sign in to Fanficly Cloud")
    }

    private var state: State {
        if !cloud.isSignedIn { return cloud.isSigningIn ? .syncing : .off }
        if cloud.isSyncing { return .syncing }
        if cloud.lastError != nil { return .failed }
        return .synced
    }

    private enum State { case off, syncing, synced, failed }

    private var title: LocalizedStringKey {
        switch state {
        case .off: "Not on Fanficly Cloud"
        case .syncing: "Syncing with Fanficly Cloud"
        case .synced: "Synced with Fanficly Cloud"
        case .failed: "Couldn't sync with Fanficly Cloud"
        }
    }

    private var symbol: String {
        switch state {
        case .off, .syncing: "icloud"
        case .synced: "checkmark.icloud"
        case .failed: "exclamationmark.icloud"
        }
    }

    private var tint: Color {
        switch state {
        case .off, .syncing: .secondary
        case .synced: .green
        case .failed: .orange
        }
    }
}
