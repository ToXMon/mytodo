import SwiftUI
import OpenSkyCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("AI data use") {
                    NavigationLink("AI data use") {
                        AIDataUseView()
                    }
                    .accessibilityIdentifier("settings.aiDataUse")
                }

                Section("Desktop bridge") {
                    NavigationLink("Mode B host") {
                        ModeBSettingsView()
                    }
                }

                #if APPSTORE_EDITION
                Section("Credits") {
                    NavigationLink("Credit packs") {
                        CreditsView()
                    }
                    Button("Delete account", role: .destructive) {
                        Task {
                            _ = await model.session.credits.requestAccountDeletion()
                        }
                    }
                    .accessibilityIdentifier("settings.deleteAccount")
                }
                #else
                Section("API keys") {
                    Text("Bring-your-own keys are stored only in the iOS Keychain.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    NavigationLink("Manage keys") {
                        BYOKSettingsView()
                    }
                    .accessibilityIdentifier("settings.byok")
                }
                #endif

                Section("About") {
                    LabeledContent("Edition", value: model.edition == .appStore ? "App Store" : "Open Source")
                    LabeledContent("Version", value: "0.3.0")
                }

                #if DEBUG
                Section("Debug") {
                    Button("Present destructive sheet") {
                        model.showSettings = false
                        Task { @MainActor in
                            // Let the settings sheet finish dismissing before
                            // presenting the confirmation sheet on RootView.
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            await model.session.presentDemoDestructiveConfirmation()
                            model.showDestructiveSheet = true
                        }
                    }
                    .accessibilityIdentifier("settings.debugDestructive")
                }
                #endif
            }
            .navigationTitle(AppCopy.Session.settings)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#if !APPSTORE_EDITION
struct BYOKSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var surplus = ""
    @State private var akash = ""
    @State private var saved = false

    var body: some View {
        Form {
            SecureField("Surplus Intelligence key", text: $surplus)
                .accessibilityIdentifier("byok.surplus")
            SecureField("AkashML key", text: $akash)
                .accessibilityIdentifier("byok.akash")
            Button("Save to Keychain") {
                Task {
                    if !surplus.isEmpty {
                        try? await model.keyStore.write(surplus, for: .surplusAPIKey)
                    }
                    if !akash.isEmpty {
                        try? await model.keyStore.write(akash, for: .akashMLAPIKey)
                    }
                    saved = true
                }
            }
            if saved {
                Text("Saved")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("API keys")
        .task {
            surplus = (try? await model.keyStore.read(.surplusAPIKey)) ?? ""
            akash = (try? await model.keyStore.read(.akashMLAPIKey)) ?? ""
        }
    }
}
#endif
