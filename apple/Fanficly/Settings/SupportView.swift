import SwiftUI
import SwiftData
#if canImport(UIKit)
import UIKit
#endif

/// Settings → About → Get Help: the diagnostics a report carries, shown in
/// full before anything is sent, with GitHub Discussions (public) and email
/// (private). Both open with the diagnostics already in the text, in the
/// browser and the default mail app, where the reader can still edit them.
struct SupportView: View {
    @Environment(AuthState.self) private var auth
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(\.appOnAccent) private var onAccent
    @State private var snapshot: Snapshot?
    @State private var copied = false

    private struct Snapshot {
        var diagnostics: SupportDiagnostics
        var now: Date
        var text: String { diagnostics.text(now: now) }
    }

    var body: some View {
        List {
            Section("Sent with your message") {
                Text(snapshot?.text ?? SupportDiagnostics.header)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("support.diagnostics")
                Button {
                    guard let snapshot else { return }
                    #if canImport(UIKit)
                    UIPasteboard.general.string = snapshot.text
                    #endif
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityIdentifier("support.copy")
            }
            Section {
                VStack(spacing: 10) {
                    Button {
                        if let snapshot { openURL(SupportLinks.discussion(snapshot.diagnostics, now: snapshot.now)) }
                    } label: {
                        destinationLabel("Ask in GitHub Discussions", tag: "Public", systemImage: "bubble.left.and.bubble.right")
                            .foregroundStyle(onAccent)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Ask in GitHub Discussions, public")
                    .accessibilityInputLabels(["Ask in GitHub Discussions", "GitHub Discussions"])
                    .accessibilityIdentifier("support.discussion")
                    Button {
                        if let snapshot { openURL(SupportLinks.email(snapshot.diagnostics, now: snapshot.now)) }
                    } label: {
                        destinationLabel("Email the developer", tag: "Private", systemImage: "envelope")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Email the developer, private")
                    .accessibilityInputLabels(["Email the developer", "Email"])
                    .accessibilityIdentifier("support.email")
                }
                .controlSize(.large)
                .disabled(snapshot == nil)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("Get Help")
        .task {
            snapshot = Snapshot(diagnostics: .current(auth: auth, context: context), now: Date())
        }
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
