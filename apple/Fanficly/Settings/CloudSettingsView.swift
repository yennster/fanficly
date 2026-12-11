import AuthenticationServices
import SwiftData
import SwiftUI

/// Settings → Fanficly Cloud: the optional sign-in that syncs this app's
/// library with the reader's other devices, the web and their AI assistant,
/// and brings Cloud+ bought on the web. Signing in opens Fanficly Cloud's own
/// page in the system's web sign-in sheet (an emailed code, no password).
struct CloudSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var confirmingSignOut = false
    private let cloud = CloudSync.shared

    var body: some View {
        List {
            if cloud.isSignedIn {
                signedIn
            } else {
                signedOut
            }
        }
        .navigationTitle("Fanficly Cloud")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Sign out of Fanficly Cloud?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { cloud.signOut() }
        } message: {
            Text("Your library stays on this device and on Fanficly Cloud, but they stop syncing until you sign in again.")
        }
    }

    @ViewBuilder private var signedIn: some View {
        Section {
            LabeledContent("Signed in as") { Text(cloud.email ?? "…") }
            if let plan = cloud.planName {
                LabeledContent("Plan") { Text(plan) }
            }
        } footer: {
            Text("Your library, notes, tags, folders, stars, reading places and reading time sync with Fanficly Cloud and your other devices automatically. Chapter text stays on this device.")
        }
        Section {
            Button {
                Task { await cloud.syncNow(context: context) }
            } label: {
                HStack {
                    Text("Sync Now")
                    Spacer()
                    if cloud.isSyncing { ProgressView() }
                }
            }
            .disabled(cloud.isSyncing)
            LabeledContent("Last synced") {
                if let date = cloud.lastSyncedAt {
                    Text(date, format: .relative(presentation: .named))
                } else {
                    Text("Not yet")
                }
            }
            if let error = cloud.lastError {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .foregroundStyle(.orange)
            }
        }
        Section {
            Link(destination: FanficlyCloud.origin) {
                Label("Open Fanficly Cloud", systemImage: "arrow.up.right.square")
            }
            Link(destination: FanficlyCloud.connectURL) {
                Label("Connect Claude or ChatGPT", systemImage: "arrow.up.right.square")
            }
        }
        Section {
            Button("Sign Out", role: .destructive) { confirmingSignOut = true }
        }
    }

    @ViewBuilder private var signedOut: some View {
        Section {
            Text("Fanficly Cloud is an optional account. Signed in, your library, notes, tags, folders, stars, reading places and reading time sync on their own between this device, your other Fanficly apps on iPhone, iPad, Mac and Windows, and the web, and an AI assistant like Claude or ChatGPT can find and update your library when you ask it to. Chapter text stays on your device.")
            Button {
                Task { await signIn() }
            } label: {
                HStack {
                    Text("Sign In to Fanficly Cloud")
                    Spacer()
                    if cloud.isSigningIn || cloud.isSyncing { ProgressView() }
                }
            }
            .disabled(cloud.isSigningIn)
            if let error = cloud.lastError {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .foregroundStyle(.orange)
            }
        } footer: {
            Text("Signing in sends a 6-digit code to your email; there's no password. A new account starts free. Without signing in, Fanficly never talks to any server but AO3.")
        }
        Section {
            Link(destination: FanficlyCloud.origin) {
                Label("About Fanficly Cloud", systemImage: "arrow.up.right.square")
            }
            Link(destination: FanficlyCloud.privacyURL) {
                Label("Fanficly Cloud's privacy policy", systemImage: "arrow.up.right.square")
            }
        }
    }

    private func signIn() async {
        let session = webAuthenticationSession
        await cloud.signIn(context: context) { url in
            do {
                // Ephemeral: the sign-in page keeps no cookies, and iOS
                // doesn't ask whether Fanficly may use cloud.fanficly.app.
                return try await session.authenticate(using: url,
                                                      callbackURLScheme: FanficlyCloud.callbackScheme,
                                                      preferredBrowserSession: .ephemeral)
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                return nil
            }
        }
    }
}
