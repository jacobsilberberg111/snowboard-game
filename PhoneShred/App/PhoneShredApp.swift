import SwiftUI

@main
struct PhoneShredApp: App {
    @StateObject private var settings = GameSettings()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .statusBarHidden(true)
                .preferredColorScheme(.dark)
                .persistentSystemOverlays(.hidden)
        }
    }
}

enum Screen {
    case menu, howTo, settings, game
}

struct RootView: View {
    @EnvironmentObject var settings: GameSettings
    @State private var screen: Screen = .menu

    var body: some View {
        ZStack {
            Palette.night.ignoresSafeArea()
            switch screen {
            case .menu:
                MenuView(go: { screen = $0 })
            case .howTo:
                HowToView(back: { screen = .menu })
            case .settings:
                SettingsView(back: { screen = .menu })
            case .game:
                GameView(settings: settings, exit: { screen = .menu })
            }
        }
    }
}
