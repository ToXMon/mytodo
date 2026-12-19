import SwiftUI
import WebKit

struct BrowserAgentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var urlString = "https://example.com"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    TextField("URL", text: $urlString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("browser.url")
                    Button("Go") {
                        load()
                    }
                }
                .padding(8)

                WebViewRepresentable(
                    urlString: urlString,
                    actuator: model.session.webActuator
                )
            }
            .navigationTitle(AppCopy.Session.openBrowser)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func load() {
        // Trigger representable refresh via identity change of urlString binding.
        let current = urlString
        urlString = current
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    let urlString: String
    let actuator: WebViewActuator

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        actuator.webView = webView
        if let url = URL(string: urlString) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        actuator.webView = webView
        if let url = URL(string: urlString), webView.url?.absoluteString != url.absoluteString {
            webView.load(URLRequest(url: url))
        }
    }
}
