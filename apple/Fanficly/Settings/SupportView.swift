import SwiftUI
import SwiftData

/// Settings → About → Get Help: GitHub Discussions (public) and email
/// (private). Both open with the diagnostics already in the text, read when
/// tapped, in the browser and the default mail app, where the reader sees
/// and can edit them before sending.
struct SupportView: View {
    @Environment(AuthState.self) private var auth
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(\.appOnAccent) private var onAccent

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Button {
                        openURL(SupportLinks.discussion(.current(auth: auth, context: context)))
                    } label: {
                        destinationLabel("Ask in GitHub Discussions", tag: "Public", systemImage: "bubble.left.and.bubble.right")
                            .foregroundStyle(onAccent)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Ask in GitHub Discussions, public")
                    .accessibilityInputLabels(["Ask in GitHub Discussions", "GitHub Discussions"])
                    .accessibilityIdentifier("support.discussion")
                    Button {
                        openURL(SupportLinks.email(.current(auth: auth, context: context)))
                    } label: {
                        destinationLabel("Email the developer", tag: "Private", systemImage: "envelope")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Email the developer, private")
                    .accessibilityInputLabels(["Email the developer", "Email"])
                    .accessibilityIdentifier("support.email")
                }
                .controlSize(.large)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("Get Help")
    }

    private func destinationLabel(_ title: LocalizedStringKey, tag: LocalizedStringKey, systemImage: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Label(title, systemImage: systemImage).fontWeight(.semibold)
                Text(tag).font(.caption).opacity(0.8)
            }
            VStack(spacing: 2) {
                Label(title, systemImage: systemImage).fontWeight(.semibold)
                Text(tag).font(.caption).opacity(0.8)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// "Email the developer" anywhere but Get Help (the content policy): the same
/// email, with the diagnostics read when it's tapped.
struct SupportEmailButton: View {
    @Environment(AuthState.self) private var auth
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Email the developer") {
            openURL(SupportLinks.email(.current(auth: auth, context: context)))
        }
    }
}
