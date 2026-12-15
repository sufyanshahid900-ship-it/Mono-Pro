import CommonCrypto
import SwiftUI

/// Shown only the first time the app is opened after it is installed.
/// The password itself is not stored — only a salted SHA-256 hash is compared,
/// so it cannot be read out of the app.
struct PasswordView: View {
    var onUnlock: () -> Void

    private static let salt = "MonoLock::v1::7bQ2::"
    private static let expected =
        "5cac9fcf11618c30cd6c1a3f00252cd5b8b8bd9b71ddceecb6ff539de45d2d3d"

    @State private var entry = ""
    @State private var message = ""
    @State private var locked = false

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
                    Text("UNLOCK")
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
        if hash(entry) == Self.expected {
            UserDefaults.standard.set(true, forKey: "unlocked")
            onUnlock()
        } else {
            entry = ""
            message = "Wrong password"
            locked = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { locked = false }
        }
    }

    private func hash(_ password: String) -> String {
        let data = Data((Self.salt + password).utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { ptr in
            _ = CC_SHA256(ptr.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static var isUnlocked: Bool { UserDefaults.standard.bool(forKey: "unlocked") }
}
