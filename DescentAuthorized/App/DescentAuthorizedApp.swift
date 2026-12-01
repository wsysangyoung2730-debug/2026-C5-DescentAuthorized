import SwiftUI
import UIKit

final class LandscapeAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if #available(iOS 26.0, *) { return .all }
        return .landscape
    }
}

enum LandscapeOrientationController {
    @MainActor
    static func requestLandscape() {
        // Modern iPad windows follow the device and can be resized independently.
        // The game host handles an unsuitable viewport without rotating the window.
        if #available(iOS 26.0, *) { return }
        for case let windowScene as UIWindowScene in UIApplication.shared.connectedScenes {
            applyLandscape(to: windowScene)

            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                applyLandscape(to: windowScene)
            }
        }
    }

    @MainActor
    private static func applyLandscape(to windowScene: UIWindowScene) {
        guard !windowScene.interfaceOrientation.isLandscape else { return }
        windowScene.windows.first?.rootViewController?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
        windowScene.requestGeometryUpdate(
            .iOS(interfaceOrientations: .landscape)
        )
    }
}

@main
struct DescentAuthorizedApp: App {
    @UIApplicationDelegateAdaptor(LandscapeAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var appSettings = AppSettings()
    @StateObject private var gameCenter: GameCenterManager
    @StateObject private var gameFeedback: GameFeedbackManager
    @StateObject private var gameSession: GameSessionStore

    init() {
        let gameCenter = GameCenterManager()
        let gameFeedback = GameFeedbackManager()
        _gameCenter = StateObject(wrappedValue: gameCenter)
        _gameFeedback = StateObject(wrappedValue: gameFeedback)
        #if DEBUG
        let previewStore = ExpansionPreviewSupport.makeStore()
        _gameSession = StateObject(wrappedValue: GameSessionStore(saveStore: previewStore,
            achievementReporter: previewStore == nil ? gameCenter : nil))
        #else
        _gameSession = StateObject(wrappedValue: GameSessionStore(achievementReporter: gameCenter))
        #endif
    }

    private var isFloor9Preview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--floor9-preview")
        #else
        false
        #endif
    }

    #if DEBUG
    private var tourPreviewScene: FloorSceneID {
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-tour-qa-scene"), arguments.indices.contains(flag + 1),
           let sceneID = FloorSceneID(rawValue: arguments[flag + 1]) { return sceneID }
        if let flag = arguments.firstIndex(of: "-tour-qa-room"), arguments.indices.contains(flag + 1),
           arguments[flag + 1] == "boss" { return .floor07CoordinateAdministrator }
        return .floor07CoordinateResidue
    }
    #endif

    @ViewBuilder private var initialView: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--glyph-fidelity") { GlyphFidelityPreview() }
        else if ProcessInfo.processInfo.arguments.contains("-tour-qa-view") {
            TourRoomView(sceneID: tourPreviewScene, onExit: {})
        }
        else if isFloor9Preview { Floor9MotionPreview() } else { HomeView() }
        #else
        HomeView()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            initialView
                .environmentObject(appSettings)
                .environmentObject(gameCenter)
                .environmentObject(gameFeedback)
                .environmentObject(gameSession)
                .alert(item: $gameSession.presentedError) { error in
                    Alert(
                        title: Text(error.title),
                        message: Text(error.message),
                        dismissButton: .default(Text("확인"))
                    )
                }
                .onChange(of: scenePhase) { _, phase in
                    if !isFloor9Preview { gameCenter.setApplicationActive(phase == .active) }
                    if phase == .active {
                        LandscapeOrientationController.requestLandscape()
                    } else if phase == .inactive || phase == .background {
                        if !isFloor9Preview { gameSession.saveForLifecycleTransition() }
                    }
                }
                .task {
                    LandscapeOrientationController.requestLandscape()
                    if !isFloor9Preview { gameCenter.authenticate() }
                    gameFeedback.apply(settings: appSettings.settings)
                }
                .onChange(of: gameSession.eventSequence) { _, _ in
                    gameFeedback.consume(
                        gameSession.latestEvents,
                        settings: appSettings.settings,
                        enemyActionPresentation: gameSession.currentEnemyActionPresentation
                    )
                }
                .onChange(of: appSettings.settings) { _, settings in
                    gameFeedback.apply(settings: settings)
                }
                .fullScreenCover(item: $gameCenter.authenticationRequest) { request in
                    GameCenterAuthenticationView(viewController: request.viewController)
                        .ignoresSafeArea()
                        .onDisappear {
                            gameCenter.finishAuthenticationPresentation()
                        }
                }
        }
    }
}
