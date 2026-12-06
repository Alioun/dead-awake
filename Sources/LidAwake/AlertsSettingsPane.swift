import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LidAwakeCore
import SwiftUI

/// Which alerts go out, and the phone that gets them as ntfy pushes while the lid is closed.
struct AlertsSettingsPane: View {
    @ObservedObject var preferences: AlertPreferences
    let alerts: AlertCenter

    @State private var token = ""
    /// The token as read from the Keychain, so only a changed one is written back.
    @State private var loadedToken = ""
    /// The server as typed. It is saved once the user is done, so no half-typed host gets the token.
    @State private var server = ""
    @State private var confirmsNewTopics = false
    @FocusState private var tokenFocused: Bool
    @FocusState private var serverFocused: Bool

    var body: some View {
        Form {
            Section {
                Toggle("An agent is waiting for you", isOn: $preferences.agentWaiting)
                    .toggleStyle(.switch)
                Toggle(isOn: $preferences.workDone) {
                    Text("All work is done")
                    Text("While the Mac waits to sleep")
                }
                .toggleStyle(.switch)
                Toggle("A protection stopped the session", isOn: $preferences.protectionStopped)
                    .toggleStyle(.switch)
                Toggle("Each agent that finishes", isOn: $preferences.agentFinished)
                    .toggleStyle(.switch)
            }
            Section {
                Toggle(isOn: Binding(get: { preferences.pushesEnabled }, set: { preferences.setPushesEnabled($0) })) {
                    Text("Send alerts to my phone")
                    Text("With the lid closed, as ntfy pushes")
                }
                .toggleStyle(.switch)
                if let link = preferences.subscribeLink {
                    subscribeRow(link)
                }
            }
            Section {
                TextField(text: $server, prompt: Text(verbatim: AlertPreferences.defaultServer)) {
                    Text("Server")
                    if AlertPreferences.serverURL(server) == nil {
                        Text("Enter an address such as \(AlertPreferences.defaultServer)")
                    }
                }
                .focused($serverFocused)
                .onSubmit(saveServer)
                .onChange(of: serverFocused) { focused in
                    if !focused { saveServer() }
                }
                SecureField(text: $token, prompt: Text("None")) {
                    Text("Access token")
                    Text("For a self-hosted server. Kept in the Keychain.")
                }
                .focused($tokenFocused)
                .onSubmit(saveToken)
                .onChange(of: tokenFocused) { focused in
                    if !focused { saveToken() }
                }
            }
            .disabled(!preferences.pushesEnabled)
        }
        .formStyle(.grouped)
        .onAppear {
            token = alerts.token ?? ""
            loadedToken = token
            server = preferences.server
        }
        // Switching panes or quitting may not end the field's focus first. Closing the window ends
        // it in SettingsWindowController.
        .onDisappear(perform: save)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in save() }
        .confirmationDialog("Make new topics?", isPresented: $confirmsNewTopics) {
            Button("Make new topics") { preferences.newTopics() }
        } message: {
            Text("The phone stops getting alerts until it scans the new code.")
        }
    }

    private func save() {
        saveServer()
        saveToken()
    }

    private func saveToken() {
        guard token != loadedToken else { return }
        alerts.setToken(token)
        loadedToken = token
    }

    private func saveServer() {
        if server != preferences.server {
            preferences.server = server
        }
    }

    private func subscribeRow(_ link: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            QRCodeView(text: link)
                .frame(width: 112, height: 112)
                .accessibilityLabel(Text("QR code for the alert topic"))
            VStack(alignment: .leading, spacing: 8) {
                Text("Scan the code with the phone's camera, then subscribe in the ntfy app.")
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: link)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
                HStack(spacing: 8) {
                    Button("Copy link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link, forType: .string)
                    }
                    Button("New topics…") { confirmsNewTopics = true }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// A QR code drawn sharp at any size, dark on white in both appearances so every camera reads it.
private struct QRCodeView: View {
    let text: String

    var body: some View {
        Group {
            if let image = Self.image(for: text) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                Color.clear
            }
        }
        .padding(6)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private static func image(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        // Scaled in whole steps here, so each module stays a sharp square at any display scale.
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cgImage = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width / 12, height: output.extent.height / 12))
    }
}
