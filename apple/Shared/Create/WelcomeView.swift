import SwiftUI

/// Shown once on first launch: what the app does, in three lines, then straight to Create
struct WelcomeView: View {
    let onContinue: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                ZStack {
                    Circle().fill(Theme.accentGradient)
                    Image(systemName: "sparkles")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 92, height: 92)
                .accessibilityHidden(true)
                .padding(.top, 36)

                VStack(spacing: 8) {
                    Text("Welcome to \(Brand.name)")
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                    Text("Turn your words into pictures.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                VStack(alignment: .leading, spacing: 22) {
                    feature("text.bubble", "Describe it, see it",
                            "Write what you imagine and pick a style. Your picture appears in moments.")
                    feature("lock.shield", "Private by design",
                            "Pictures are made right on this device, so your ideas stay yours, even offline.")
                    feature("character.bubble", "Write in Arabic",
                            "Type your idea in Arabic, and the app can translate it into a prompt the model understands.")
                }
                .frame(maxWidth: 460)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: onContinue) {
                Text("Get started")
            }
            .buttonStyle(.primary)
            .keyboardShortcut(.defaultAction)
            .frame(maxWidth: 460)
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
        #if os(macOS)
        .frame(width: 520, height: 600)
        #endif
    }

    private func feature(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Theme.accent)
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    WelcomeView {}
}
