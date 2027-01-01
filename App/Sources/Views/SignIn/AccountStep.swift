import SwiftUI

/// The second page of the way into the app, after the first service: what a Sonora account is good for, and the
/// sign-in to it, which can be skipped.
struct AccountStep: View {
    let small: Bool
    let room: CGFloat
    /// Called once the listener is signed in or goes on without an account. It may come twice.
    let done: () -> Void

    @Environment(AppModel.self) private var app
    @State private var joining = false

    private var joined: Bool { app.own.account != nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                WelcomeMark(small: small)
                VStack(spacing: 8) {
                    Text(Words.onboardingAccountTitle)
                        .type(.title1)
                        .foregroundStyle(Theme.title)
                        .accessibilityAddTraits(.isHeader)
                    Text(Words.onboardingAccountDetail).type(.callout).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: small ? 14 : 20) {
                    Reason(icon: "users-round", text: Words.onboardingAccountShare)
                    Reason(icon: "monitor-speaker", text: Words.onboardingAccountDevices)
                    Reason(icon: "circle-user-round", text: Words.onboardingAccountProfile)
                }
                .padding(.top, small ? 24 : 36)
                Spacer(minLength: small ? 24 : 36)
                VStack(spacing: 10) {
                    CapsuleButton(title: Words.settingsProviderSignIn) { joining = true }
                    CapsuleButton(title: Words.onboardingSkip, filled: false, action: done)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity, minHeight: room)
        }
        .scrollBounceBehavior(.basedOnSize)
        .sheet(isPresented: $joining, onDismiss: { if joined { done() } }) { OwnAccountSheet() }
        // The sheet may be gone before the server has answered.
        .onChange(of: joined) { _, joined in
            guard joined else { return }
            if joining { joining = false } else { done() }
        }
    }
}

/// One thing the account is good for.
private struct Reason: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 16) {
            Icon(icon, size: 24).foregroundStyle(Theme.title)
            Text(text).type(.calloutMedium).foregroundStyle(Theme.body)
        }
        .accessibilityElement(children: .combine)
    }
}
