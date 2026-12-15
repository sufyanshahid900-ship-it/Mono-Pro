import SwiftUI

struct SplashView: View {
    var body: some View {
        ZStack {
            Color.monoBg.ignoresSafeArea()
            Text("Welcome to\nMono Pro")
                .font(.system(size: 28, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundColor(.white)
                .padding(24)
        }
    }
}
