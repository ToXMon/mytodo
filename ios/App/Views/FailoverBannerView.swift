import SwiftUI

struct FailoverBannerView: View {
    let kind: FailoverBannerKind
    var onDismiss: () -> Void
    var onTryAgain: () -> Void

    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("failover.banner")
            HStack {
                if kind == .unavailable {
                    Button(AppCopy.Failover.tryAgain, action: onTryAgain)
                        .accessibilityIdentifier("failover.tryAgain")
                }
                Button(AppCopy.Failover.details) {}
                Spacer()
                Button("Dismiss", action: onDismiss)
            }
            .font(.footnote)
        }
        .padding(12)
        .background(Color.blue.opacity(0.12))
        .task(id: kind) {
            hideTask?.cancel()
            guard kind != .unavailable else { return }
            hideTask = Task {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard !Task.isCancelled else { return }
                onDismiss()
            }
        }
    }

    private var message: String {
        switch kind {
        case .surplusToAkash: return AppCopy.Failover.surplusToAkash
        case .akashToSurplus: return AppCopy.Failover.akashToSurplus
        case .backOnSurplus: return AppCopy.Failover.backOnSurplus
        case .backOnAkash: return AppCopy.Failover.backOnAkash
        case .unavailable: return AppCopy.Failover.unavailable
        }
    }
}
