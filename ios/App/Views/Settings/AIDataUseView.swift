import SwiftUI

struct AIDataUseView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(AppCopy.Consent.intro)
                Text(AppCopy.Consent.surplusName).font(.headline)
                Text(AppCopy.Consent.surplusDetail)
                Text(AppCopy.Consent.akashName).font(.headline)
                Text(AppCopy.Consent.akashDetail)
                Text(AppCopy.Consent.whatIsSent).font(.headline)
                ForEach(AppCopy.Consent.sentItems, id: \.self) { Text("• \($0)") }
                Text(AppCopy.Consent.whatIsNotSent).font(.headline)
                ForEach(AppCopy.Consent.notSentItems, id: \.self) { Text("• \($0)") }
                Text(AppCopy.Consent.footer).font(.footnote).foregroundStyle(.secondary)

                Button(AppCopy.Consent.turnOffCloudAI, role: .destructive) {
                    Task { await model.revokeConsent() }
                }
                .accessibilityIdentifier("settings.turnOffCloudAI")

                if !model.session.recentTelemetry.isEmpty {
                    Text("Recent activity")
                        .font(.headline)
                        .padding(.top)
                    ForEach(Array(model.session.recentTelemetry.enumerated()), id: \.offset) { _, record in
                        VStack(alignment: .leading) {
                            Text("\(record.provider.rawValue) · \(record.model)")
                            Text("status \(record.status) · tier \(record.tier.rawValue)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("AI data use")
    }
}
