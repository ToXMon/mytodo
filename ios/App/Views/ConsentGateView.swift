import SwiftUI

/// Blocking AI consent gate (CMP-02, CMP-03). Not a sheet, alert, or banner.
struct ConsentGateView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(AppCopy.Consent.title)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("consent.title")

                    Text(AppCopy.Consent.intro)

                    Group {
                        Text(AppCopy.Consent.surplusName)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(AppCopy.Consent.surplusDetail)
                        Text(AppCopy.Consent.akashName)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(AppCopy.Consent.akashDetail)
                    }

                    Text(AppCopy.Consent.whatIsSent)
                        .font(.headline)
                    bulletList(AppCopy.Consent.sentItems)

                    Text(AppCopy.Consent.whatIsNotSent)
                        .font(.headline)
                    bulletList(AppCopy.Consent.notSentItems)

                    Text(AppCopy.Consent.footer)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 12) {
                    Button(AppCopy.Consent.allowCloudAI) {
                        Task { await model.acceptConsent() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("consent.allow")
                    .accessibilityHint(AppCopy.Consent.acceptHint)

                    Button(AppCopy.Consent.useOnDeviceOnly) {
                        Task { await model.declineConsent() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("consent.decline")

                    HStack(spacing: 16) {
                        Button(AppCopy.Consent.privacyPolicy) {
                            if let url = URL(string: "https://example.com/privacy") {
                                openURL(url)
                            }
                        }
                        Button(AppCopy.Consent.howDataIsHandled) {
                            if let url = URL(string: "https://example.com/data") {
                                openURL(url)
                            }
                        }
                    }
                    .font(.footnote)
                }
                .padding(24)
                .background(.bar)
            }
            .interactiveDismissDisabled(true)
            .navigationBarBackButtonHidden(true)
        }
    }

    private func bulletList(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: 8) {
                    Text("•")
                    Text(item)
                }
            }
        }
    }
}
