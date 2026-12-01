import Foundation
import GameKit
import Network
import UIKit

@MainActor
protocol GameAchievementReporting: AnyObject {
    func submit(_ updates: [GameAchievementUpdate], learnedSpells: Set<SpellID>)
}

enum GameCenterAuthenticationState: Equatable {
    case notStarted
    case authenticating
    case authenticated(displayName: String)
    case unavailable
}

struct GameCenterAuthenticationRequest: Identifiable {
    let id = UUID()
    let viewController: UIViewController
}

@MainActor
final class GameCenterManager: ObservableObject, GameAchievementReporting {
    @Published private(set) var authenticationState: GameCenterAuthenticationState = .notStarted
    @Published private(set) var lastSyncError: String?
    @Published var authenticationRequest: GameCenterAuthenticationRequest?

    private let defaults: UserDefaults
    private let ledgerKey: String
    private var ledger: GameAchievementLedger
    private var reportQueue = GameAchievementReportQueue()
    private var pathMonitor: NWPathMonitor?
    private var isApplicationActive = true
    private var didInstallAuthenticationHandler = false

    init(
        defaults: UserDefaults = .standard,
        ledgerKey: String = "game-center.achievement-ledger.v2"
    ) {
        self.defaults = defaults
        self.ledgerKey = ledgerKey
        if let data = defaults.data(forKey: ledgerKey),
           let restoredLedger = try? JSONDecoder().decode(
               GameAchievementLedger.self,
               from: data
           ) {
            ledger = restoredLedger
        } else {
            ledger = GameAchievementLedger()
        }
    }

    deinit {
        pathMonitor?.cancel()
    }

    var isAuthenticated: Bool {
        if case .authenticated = authenticationState { return true }
        return false
    }

    var statusTitle: String {
        switch authenticationState {
        case .notStarted:
            "연결 대기"
        case .authenticating:
            "로그인 확인 중"
        case let .authenticated(displayName):
            displayName
        case .unavailable:
            "사용할 수 없음"
        }
    }

    func authenticate(force: Bool = false) {
        startNetworkMonitoringIfNeeded()
        if didInstallAuthenticationHandler && !force {
            flushPendingAchievements()
            return
        }

        didInstallAuthenticationHandler = true
        authenticationState = .authenticating
        lastSyncError = nil

        GKLocalPlayer.local.authenticateHandler = { [weak self] viewController, error in
            Task { @MainActor in
                self?.handleAuthentication(
                    viewController: viewController,
                    error: error
                )
            }
        }
    }

    func submit(_ updates: [GameAchievementUpdate], learnedSpells: Set<SpellID>) {
        ledger.merge(updates, learnedSpells: learnedSpells)
        persistLedger()
        flushPendingAchievements()
    }

    func finishAuthenticationPresentation() {
        authenticationRequest = nil
        if GKLocalPlayer.local.isAuthenticated {
            markAuthenticated()
        } else if authenticationState == .authenticating {
            authenticationState = .unavailable
        }
    }

    func setApplicationActive(_ active: Bool) {
        isApplicationActive = active
        guard active, didInstallAuthenticationHandler else { return }
        if GKLocalPlayer.local.isAuthenticated {
            markAuthenticated()
        } else if authenticationRequest == nil {
            authenticationState = .unavailable
        }
    }

    func retryPendingAchievements() {
        flushPendingAchievements()
    }

    private func startNetworkMonitoringIfNeeded() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                self?.flushPendingAchievements()
            }
        }
        pathMonitor = monitor
        monitor.start(queue: DispatchQueue(label: "descent-authorized.achievement-connectivity"))
    }

    private func handleAuthentication(
        viewController: UIViewController?,
        error: Error?
    ) {
        if let viewController {
            authenticationState = .authenticating
            authenticationRequest = GameCenterAuthenticationRequest(
                viewController: viewController
            )
            return
        }

        authenticationRequest = nil
        if GKLocalPlayer.local.isAuthenticated {
            markAuthenticated()
        } else {
            authenticationState = .unavailable
            lastSyncError = error?.localizedDescription
        }
    }

    private func markAuthenticated() {
        authenticationState = .authenticated(
            displayName: GKLocalPlayer.local.displayName
        )
        lastSyncError = nil
        flushPendingAchievements()
    }

    private var authenticatedPlayerID: String? {
        guard GKLocalPlayer.local.isAuthenticated,
              GKLocalPlayer.local.scopedIDsArePersistent() else { return nil }
        let id = GKLocalPlayer.local.gamePlayerID
        return id.isEmpty ? nil : id
    }

    private func flushPendingAchievements() {
        guard isApplicationActive,
              let playerID = authenticatedPlayerID,
              let batch = reportQueue.begin(for: playerID, ledger: ledger) else { return }
        lastSyncError = nil
        let achievements = batch.updates.map { update in
            let achievement = GKAchievement(identifier: update.id.rawValue)
            achievement.percentComplete = Double(update.percentComplete)
            achievement.showsCompletionBanner = update.percentComplete == 100
            return achievement
        }

        GKAchievement.report(achievements) { [weak self] error in
            Task { @MainActor in
                self?.finishReporting(batch: batch, error: error)
            }
        }
    }

    private func finishReporting(
        batch: GameAchievementReportQueue.Batch,
        error: Error?
    ) {
        guard let completion = reportQueue.finish(
            batch,
            succeeded: error == nil,
            currentPlayerID: authenticatedPlayerID,
            ledger: &ledger
        ) else { return }
        persistLedger()
        lastSyncError = completion.shouldShowError ? error?.localizedDescription : nil
        if completion.shouldRetry { flushPendingAchievements() }
    }

    private func persistLedger() {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        defaults.set(data, forKey: ledgerKey)
    }
}
