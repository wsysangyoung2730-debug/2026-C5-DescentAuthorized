import Foundation
import GameKit
import Network
import UIKit

@MainActor
protocol GameAchievementReporting: AnyObject {
    func submit(_ updates: [GameAchievementUpdate], learnedSpells: Set<SpellID>)
    var leaderboardPlayerID: String? { get }
    func submitActOneClearTime(_ centiseconds: Int, for playerID: String)
}

enum GameCenterAuthenticationState: Equatable {
    case notStarted
    case authenticating
    case authenticated(displayName: String)
    case unavailable

    func newRunRecordNotice(hasLeaderboardPlayerID: Bool) -> String {
        if hasLeaderboardPlayerID {
            return "이번 완주 시간은 Game Center 순위표에 기록할 수 있습니다."
        }
        switch self {
        case .notStarted, .authenticating:
            return "Game Center 계정을 확인 중입니다. 10층 시간 측정 전에 연결돼야 이번 기록이 순위표에 올라갑니다."
        case .authenticated, .unavailable:
            return "현재는 이 기기에만 기록됩니다. 순위표에 도전하려면 10층 시간 측정 전에 Game Center 연결을 확인하세요."
        }
    }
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
    @Published private var clearTimes: ActOneClearTimeLedger
    private let clearTimesKey = "game-center.act-one-clear-times.v1"
    private var clearTimeInFlight: ActOneClearTimeLedger.Submission?
    private var retryClearTimeAfterReport = false
    private var pathMonitor: NWPathMonitor?
    private var isApplicationActive = true
    private var didInstallAuthenticationHandler = false

    init(
        defaults: UserDefaults = .standard,
        ledgerKey: String = "game-center.achievement-ledger.v2"
    ) {
        self.defaults = defaults
        self.ledgerKey = ledgerKey
        clearTimes = defaults.data(forKey: clearTimesKey)
            .flatMap { try? JSONDecoder().decode(ActOneClearTimeLedger.self, from: $0) }
            ?? ActOneClearTimeLedger()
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
            flushPendingReports()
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
                self?.flushPendingReports()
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
        flushPendingReports()
    }

    var leaderboardPlayerID: String? {
        guard GKLocalPlayer.local.isAuthenticated,
              GKLocalPlayer.local.scopedIDsArePersistent() else { return nil }
        let id = GKLocalPlayer.local.gamePlayerID
        return id.isEmpty ? nil : id
    }

    private func flushPendingAchievements() {
        guard isApplicationActive,
              let playerID = leaderboardPlayerID,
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
            currentPlayerID: leaderboardPlayerID,
            ledger: &ledger
        ) else { return }
        persistLedger()
        lastSyncError = completion.shouldShowError ? error?.localizedDescription : nil
        if completion.shouldRetry { flushPendingAchievements() }
    }

    var hasPendingActOneClearTime: Bool {
        guard let playerID = leaderboardPlayerID else { return false }
        return clearTimes.pending(for: playerID) != nil
    }

    func submitActOneClearTime(_ centiseconds: Int, for playerID: String) {
        guard clearTimes.record(centiseconds, for: playerID) else { return }
        persistClearTimes()
        if playerID == leaderboardPlayerID { flushPendingClearTime() }
    }

    func openActOneLeaderboard() async throws {
        guard let playerID = leaderboardPlayerID else { throw LeaderboardAccessError.authentication }
        flushPendingClearTime()
        let boards: [GKLeaderboard]
        do {
            boards = try await GKLeaderboard.loadLeaderboards(IDs: [ActOneLeaderboard.identifier])
        } catch {
            throw LeaderboardAccessError.connection
        }
        try Task.checkCancellation()
        guard isApplicationActive, playerID == leaderboardPlayerID else {
            throw LeaderboardAccessError.authentication
        }
        guard boards.contains(where: { $0.baseLeaderboardID == ActOneLeaderboard.identifier }) else {
            throw LeaderboardAccessError.unavailable
        }
        GKAccessPoint.shared.trigger(
            leaderboardID: ActOneLeaderboard.identifier, playerScope: .global, timeScope: .allTime,
            handler: nil
        )
    }

    private func flushPendingReports() {
        flushPendingAchievements()
        flushPendingClearTime()
    }

    private func flushPendingClearTime() {
        guard isApplicationActive, let playerID = leaderboardPlayerID,
              let submission = clearTimes.pending(for: playerID) else { return }
        guard clearTimeInFlight == nil else {
            retryClearTimeAfterReport = true
            return
        }
        clearTimeInFlight = submission
        GKLeaderboard.submitScore(
            submission.centiseconds, context: 0, player: GKLocalPlayer.local,
            leaderboardIDs: [ActOneLeaderboard.identifier]
        ) { [weak self] error in
            Task { @MainActor in
                guard let self, self.clearTimeInFlight == submission else { return }
                self.clearTimeInFlight = nil
                if error == nil {
                    self.clearTimes.acknowledge(submission)
                    self.persistClearTimes()
                }
                let shouldRetry = error == nil || self.retryClearTimeAfterReport
                    || self.leaderboardPlayerID != submission.playerID
                self.retryClearTimeAfterReport = false
                if shouldRetry { self.flushPendingClearTime() }
            }
        }
    }

    private func persistClearTimes() {
        guard let data = try? JSONEncoder().encode(clearTimes) else { return }
        defaults.set(data, forKey: clearTimesKey)
    }

    private func persistLedger() {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        defaults.set(data, forKey: ledgerKey)
    }
}

private enum LeaderboardAccessError: LocalizedError {
    case authentication, unavailable, connection

    var errorDescription: String? {
        switch self {
        case .authentication: "Game Center에 다시 연결한 뒤 순위표를 열어 주세요."
        case .connection: "순위표를 불러오지 못했습니다. 연결 상태를 확인한 뒤 다시 시도해 주세요."
        case .unavailable: "제1막 순위표를 아직 불러올 수 없습니다. 나중에 다시 시도해 주세요."
        }
    }
}
