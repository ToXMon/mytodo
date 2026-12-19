import SwiftUI

struct ModeBSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var host = ""
    @State private var message = "Mode B is off."
    @State private var connected = false

    var body: some View {
        Form {
            TextField("wss://host.example/bridge", text: $host)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("modeb.host")
            Button("Save host") {
                Task { await save() }
            }
            Button(connected ? "Disconnect" : "Connect") {
                Task { await toggle() }
            }
            .accessibilityIdentifier("modeb.connect")
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .navigationTitle("Mode B host")
    }

    private func save() async {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if trimmed.isEmpty {
                try await model.session.modeB.configure(hostURL: nil)
                message = "Mode B is off."
                connected = false
            } else if let url = URL(string: trimmed) {
                try await model.session.modeB.configure(hostURL: url)
                message = "Host saved. Plaintext ws:// is refused."
            } else {
                message = "Invalid URL."
            }
        } catch ModeBBridgeClient.BridgeError.plaintextRefused {
            message = "Plaintext ws:// is refused. Use wss://."
        } catch {
            message = error.localizedDescription
        }
    }

    private func toggle() async {
        do {
            if connected {
                await model.session.modeB.disconnect()
                connected = false
                message = "Disconnected."
            } else {
                try await model.session.modeB.connect()
                connected = true
                message = "Connected (client ready; desktop host required for actuation)."
            }
        } catch {
            message = error.localizedDescription
        }
    }
}
