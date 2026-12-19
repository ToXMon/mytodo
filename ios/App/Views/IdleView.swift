import SwiftUI

struct IdleView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text(AppCopy.appName)
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(AppCopy.Session.idleHint)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)

                Button(AppCopy.Session.startSharing) {
                    Task { await model.enterSession() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("idle.startSharing")

                Button(AppCopy.Session.openBrowser) {
                    model.showBrowser = true
                }
                .accessibilityIdentifier("idle.openBrowser")
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppCopy.Session.settings) {
                        model.showSettings = true
                    }
                    .accessibilityIdentifier("idle.settings")
                }
            }
        }
    }
}
