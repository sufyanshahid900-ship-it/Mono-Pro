import SwiftUI

/// Shown only the first time the app is opened after it is installed.
/// The password is never stored (not even as a hash). It is "correct" only when it
/// decrypts the app's encrypted config (the URLs). So the password and the URLs are
/// both protected: without the right password nothing can be decrypted or opened.
struct PasswordView: View {
    var onUnlock: () -> Void

    @State private var entry = ""
    @State private var message = ""
    @State private var locked = false
    @State private var attempts = 0

    var body: some View {
        ZStack {
            Color.monoBg.ignoresSafeArea()
            VStack(spacing: 0) {
                Text("Enter password")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(.white)
                Text("This is asked only the first time.")
                    .font(.system(size: 14))
                    .foregroundColor(.monoMuted)
                    .padding(.top, 6)
                    .padding(.bottom, 28)

                SecureField("Password", text: $entry)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .foregroundColor(.white)
                    .padding(14)
                    .background(Color.monoBar)
                    .cornerRadius(10)

                if !message.isEmpty {
                    Text(message)
                        .font(.system(size: 14))
                        .foregroundColor(.monoRed)
                        .padding(.top, 12)
                }

                Button(action: check) {
                    Text(locked ? "PLEASE WAIT…" : "UNLOCK")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.monoOnAccent)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.monoAccent)
                        .cornerRadius(12)
                }
                .disabled(locked)
                .padding(.top, 20)
            }
            .padding(24)
        }
    }

    private func check() {
        guard !locked else { return }
        if Vault.shared.unlock(password: entry) {
            onUnlock()
        } else {
            entry = ""
            attempts += 1
            message = "Wrong password"
            // Back off longer the more wrong tries there are (slows brute force).
            let delay = min(1.0 * Double(attempts), 15.0)
            locked = true
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { locked = false }
        }
    }
}
