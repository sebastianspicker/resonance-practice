import SwiftUI

struct LoginView: View {
    /// False for an installed build that was made without a server address.
    let isServerConfigured: Bool
    @EnvironmentObject private var authManager: AuthManager

    var body: some View {
        FlowPage {
            ResonanceLockup().padding(.top, AppTheme.Spacing.xLarge)
            Text("Record what you practise and get feedback at the exact place in the recording.")
                .font(.title3)
                .fixedSize(horizontal: false, vertical: true)
            if !isServerConfigured {
                Notice(
                    .problem, title: String(localized: "No server address"),
                    message: String(localized: "This version of the app was built without the address of your institution’s server. Ask whoever gave you the app.")
                )
            } else if let authError = authManager.authError {
                Notice(.problem, title: authError).accessibilityIdentifier("login.error")
            }
        } actions: {
            Button(action: authManager.signIn) {
                if authManager.isAuthenticating {
                    ProgressView().tint(AppTheme.paper).accessibilityLabel("Signing in")
                } else {
                    Text("Sign in with your university account")
                }
            }
            .buttonStyle(.primaryAction)
            .disabled(authManager.isAuthenticating || !isServerConfigured)
            FootNote("Only you see your entries until you submit them to a course.")
        }
    }
}
