import SwiftUI

struct PermissionsView: View {
    @Environment(AppModel.self) private var model
    let step: PermissionStep

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(prePrompt)
                    .font(.body)
                Spacer()
                HStack {
                    Button(AppCopy.Onboarding.notNow) {
                        Task { await model.answerPermission(allow: false) }
                    }
                    .accessibilityIdentifier("permission.notNow")
                    Spacer()
                    Button(AppCopy.Onboarding.allow) {
                        Task { await model.answerPermission(allow: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("permission.allow")
                }
            }
            .padding(24)
            .navigationTitle(AppCopy.appName)
        }
    }

    private var title: String {
        switch step {
        case .microphone: return "Microphone"
        case .speech: return "Speech recognition"
        case .screenSharing: return "Screen sharing"
        }
    }

    private var prePrompt: String {
        switch step {
        case .microphone: return AppCopy.Onboarding.micPrePrompt
        case .speech: return AppCopy.Onboarding.speechPrePrompt
        case .screenSharing: return AppCopy.Onboarding.screenPrePrompt
        }
    }
}
