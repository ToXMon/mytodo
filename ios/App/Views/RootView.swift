import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if !model.didBootstrap {
                ProgressView("Starting…")
            } else {
                switch model.route {
                case .onboarding(let page):
                    OnboardingView(page: page)
                case .consentGate:
                    ConsentGateView()
                case .permissions(let step):
                    PermissionsView(step: step)
                case .idle:
                    IdleView()
                case .session:
                    SessionView()
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { model.showDestructiveSheet },
            set: { if !$0 { Task { await model.cancelDestructive() } } }
        )) {
            if let reviewed = model.session?.pendingConfirmation {
                DestructiveConfirmationSheet(
                    reviewed: reviewed,
                    preview: model.session.confirmationPreview
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { model.showSettings },
            set: { model.showSettings = $0 }
        )) {
            SettingsView()
        }
        .sheet(isPresented: Binding(
            get: { model.showBrowser },
            set: { model.showBrowser = $0 }
        )) {
            BrowserAgentView()
                .presentationDetents([.large])
        }
    }
}
