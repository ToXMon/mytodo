import SwiftUI
import OpenSkyCore

@main
struct OpenSkyApp: App {
    @State private var model: AppModel

    init() {
        #if APPSTORE_EDITION
        Edition.bootstrap(.appStore)
        #else
        Edition.bootstrap(.openSource)
        #endif
        if ProcessInfo.processInfo.arguments.contains("-reset-state") {
            let store = ConsentStore()
            store.onboardingCompleted = false
            store.permissionsAnswered = false
            store.saveConsent(.notAsked)
            if let suite = UserDefaults(suiteName: "group.ai.opensky.app") {
                suite.removePersistentDomain(forName: "group.ai.opensky.app")
            }
        }
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task {
                    await model.bootstrap()
                }
        }
    }
}
