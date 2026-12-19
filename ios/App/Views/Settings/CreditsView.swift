import SwiftUI

struct CreditsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            #if APPSTORE_EDITION
            Section {
                LabeledContent("Balance", value: "\(model.session.credits.balance)")
            }
            Section("Credit packs") {
                if model.session.credits.products.isEmpty {
                    Text("No products loaded. StoreKit configuration required for real purchases.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.session.credits.products, id: \.id) { product in
                        Button {
                            Task { await model.session.credits.purchase(product) }
                        } label: {
                            HStack {
                                Text(product.displayName)
                                Spacer()
                                Text(product.displayPrice)
                            }
                        }
                    }
                }
            }
            #else
            Text("Credit packs are App Store edition only.")
            #endif
        }
        .navigationTitle("Credits")
        .task {
            #if APPSTORE_EDITION
            await model.session.credits.loadProducts()
            #endif
        }
    }
}
