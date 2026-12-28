import SwiftUI

struct LibraryCloudRoute: Hashable {}

/// The Library's Fanficly Cloud line over the search box: whether the library
/// syncs, and a tap opens Fanficly Cloud to sign in or check the sync. Demo
/// mode leaves it out (the store art) unless launched with `-demoCloudStatus`.
struct LibraryCloudStatus: View {
    private let cloud = CloudSync.shared

    static var isShown: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return !arguments.contains("-demoMode") || arguments.contains("-demoCloudStatus")
    }

    var body: some View {
        let phase = Phase.of(cloud)
        NavigationLink(value: LibraryCloudRoute()) {
            HStack(spacing: 6) {
                Image(systemName: phase.symbol)
                    .foregroundStyle(phase.iconStyle)
                    .accessibilityHidden(true)
                Text(phase.title)
                    .foregroundStyle(.primary)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(.secondarySystemFill), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityInputLabels([phase.title, "Fanficly Cloud"])
        .accessibilityIdentifier("library.cloudStatus")
        .accessibilityHint(phase == .off ? "Opens Fanficly Cloud to sign in." : "Opens Fanficly Cloud settings.")
        .help(phase == .off ? "Sign in to Fanficly Cloud" : "Fanficly Cloud settings")
    }

    enum Phase: Equatable {
        case off, signingIn, waiting, syncing, synced, failed

        @MainActor static func of(_ cloud: CloudSync) -> Phase {
            if !cloud.isSignedIn { return cloud.isSigningIn ? .signingIn : .off }
            if cloud.isSyncing { return .syncing }
            if cloud.lastError != nil { return .failed }
            return cloud.lastSyncedAt == nil ? .waiting : .synced
        }

        var title: LocalizedStringKey {
            switch self {
            case .off: "Not on Fanficly Cloud"
            case .signingIn: "Signing in to Fanficly Cloud"
            case .waiting: "Not synced with Fanficly Cloud yet"
            case .syncing: "Syncing with Fanficly Cloud"
            case .synced: "Synced with Fanficly Cloud"
            case .failed: "Couldn't sync with Fanficly Cloud"
            }
        }

        var symbol: String {
            switch self {
            case .off, .signingIn, .waiting: "icloud"
            case .syncing: "arrow.triangle.2.circlepath.icloud"
            case .synced: "checkmark.icloud"
            case .failed: "exclamationmark.icloud"
            }
        }

        var iconStyle: Color {
            switch self {
            case .off, .signingIn, .waiting, .syncing: .secondary
            case .synced: .green
            case .failed: .orange
            }
        }
    }
}
