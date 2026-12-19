import SwiftUI

struct OfflineBanner: View {
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded.toggle()
            } label: {
                Text(AppCopy.Offline.bar)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityHint(AppCopy.Offline.barHint)
            .accessibilityIdentifier("offline.bar")

            if expanded {
                Text(AppCopy.Offline.worksOfflineTitle)
                    .font(.headline)
                ForEach(AppCopy.Offline.worksOffline, id: \.self) { item in
                    Text("• \(item)")
                }
                Text(AppCopy.Offline.needsConnectionTitle)
                    .font(.headline)
                    .padding(.top, 4)
                ForEach(AppCopy.Offline.needsConnection, id: \.self) { item in
                    Text("• \(item)")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.18))
    }
}
