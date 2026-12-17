import SwiftUI

@main
struct MonoInternetApp: App {
    @StateObject private var engine = ReloadEngine()
    @State private var stage: Stage = .splash
    @Environment(\.scenePhase) private var scenePhase

    enum Stage { case splash, password, app }

    var body: some Scene {
        WindowGroup {
            ZStack {
                switch stage {
                case .splash:
                    SplashView().transition(.opacity)
                case .password:
                    PasswordView { withAnimation { stage = .app } }
                        .transition(.opacity)
                case .app:
                    ContentView().environmentObject(engine).transition(.opacity)
                }
            }
            .preferredColorScheme(.dark)
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    withAnimation(.easeInOut(duration: 0.4)) {
                        stage = Vault.shared.tryAutoUnlock() ? .app : .password
                    }
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            engine.setPageVisible(phase == .active)
        }
    }
}
