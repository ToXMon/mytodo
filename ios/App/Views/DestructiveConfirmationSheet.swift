import OpenSkyCore
import SwiftUI

struct DestructiveConfirmationSheet: View {
    @Environment(AppModel.self) private var model
    let reviewed: ReviewedAction
    let preview: String

    @State private var confirmEnabled = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("destructive.title")

                if preview == AppCopy.Destructive.detailsUnavailable {
                    Text(AppCopy.Destructive.cannotShowPrefix(title: title))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Text(bodyText)
                Text(preview)
                    .font(.body.monospaced())
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("destructive.preview")

                Text(AppCopy.Destructive.footer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Spacer()

                Button(confirmLabel) {
                    Task { await model.confirmDestructive() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(!confirmEnabled)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("destructive.confirm")
                .accessibilityLabel(confirmAccessibilityLabel)

                Button(AppCopy.Destructive.cancel) {
                    Task { await model.cancelDestructive() }
                }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("destructive.cancel")
            }
            .padding(24)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(false)
        .task {
            confirmEnabled = false
            try? await Task.sleep(nanoseconds: 500_000_000)
            confirmEnabled = true
        }
    }

    private var title: String {
        switch reviewed.verdict {
        case .requiresPhysicalConfirmation(.destructiveTarget(let keyword)):
            if keyword.hasPrefix("send") || keyword.hasPrefix("post") || keyword.hasPrefix("publish") {
                return AppCopy.Destructive.sendTitle
            }
            if keyword.hasPrefix("delet") || keyword.hasPrefix("remov") || keyword.hasPrefix("eras") || keyword.hasPrefix("trash") {
                return AppCopy.Destructive.deleteTitle
            }
            if keyword.hasPrefix("pay") || keyword.hasPrefix("buy") || keyword.hasPrefix("purchas") || keyword.hasPrefix("checkout") {
                return AppCopy.Destructive.payTitle
            }
            return AppCopy.Destructive.sendTitle
        case .requiresPhysicalConfirmation(.unknownTarget),
             .requiresPhysicalConfirmation(.submitsText),
             .allowed:
            return AppCopy.Destructive.sendTitle
        }
    }

    private var bodyText: String {
        let destination = ""
        let raw = AppCopy.Destructive.body(verb: "act on", object: preview, destination: destination)
        return raw
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " .", with: ".")
    }

    private var confirmLabel: String {
        switch title {
        case AppCopy.Destructive.deleteTitle: return AppCopy.Destructive.delete
        case AppCopy.Destructive.payTitle: return AppCopy.Destructive.pay("")
        default: return AppCopy.Destructive.send
        }
    }

    private var confirmAccessibilityLabel: String {
        "\(confirmLabel) \(preview)"
    }
}
