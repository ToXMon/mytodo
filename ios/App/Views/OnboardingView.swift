import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    let page: Int

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    content
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    if page > 1 {
                        Button(AppCopy.Onboarding.back) {
                            model.backOnboarding(from: page)
                        }
                        .accessibilityIdentifier("onboarding.back")
                    }
                    Spacer()
                    Button(page < 3 ? AppCopy.Onboarding.continueButton : AppCopy.Onboarding.reviewAIDataUse) {
                        model.continueOnboarding(from: page)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier(page < 3 ? "onboarding.continue" : "onboarding.reviewAI")
                }
                .padding(24)
                .background(.bar)
            }
            .navigationTitle(AppCopy.appName)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case 1:
            Text(AppCopy.Onboarding.page1Title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(AppCopy.Onboarding.page1Body)
                .font(.body)
        case 2:
            Text(AppCopy.Onboarding.page2Title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            bulletList(AppCopy.Onboarding.page2Can)
            Text(AppCopy.Onboarding.page2CannotTitle)
                .font(.title3.bold())
                .padding(.top, 8)
            bulletList(AppCopy.Onboarding.page2Cannot)
        default:
            Text(AppCopy.Onboarding.page3Line1)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(AppCopy.Onboarding.page3Line2)
            Text(AppCopy.Onboarding.page3Line3)
        }
    }

    private func bulletList(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: 8) {
                    Text("•")
                    Text(item)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
