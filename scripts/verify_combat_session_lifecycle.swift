import Foundation

// Only the Game Center boundary is supplied by the harness. The session store,
// combat rules, persistence and scene routing compile directly from production sources.
// This matches GameCenterManager.swift. The harness never connects to Game Center.
@MainActor
protocol GameAchievementReporting: AnyObject {
    func submit(_ updates: [GameAchievementUpdate], learnedSpells: Set<SpellID>)
    var leaderboardPlayerID: String? { get }
    func submitActOneClearTime(_ centiseconds: Int, for playerID: String)
}

private struct VerificationFailure: Error, CustomStringConvertible {
    let description: String
}

@main
struct CombatSessionLifecycleVerification {
    @MainActor
    static func main() async {
        do {
            try await verifyFailedNavigationPreservesPausedAttack()
            print("PASS failed checkpoint save, failed reset and rejected commands preserve paused attacks")
            try await verifyTutorialResetPreservesPausedAttack()
            print("PASS tutorial reset and restarted guide preserve a paused attack and its remaining work")
            try await verifyAttackPauseAndResume()
            print("PASS attack pause preserves HP, phase, events and snapshot; resume completes once")
            try await verifyRepeatedPauseBeforeImpact()
            print("PASS initially suspended attack and repeated pause preserve remaining presentation")
            try await verifyExitClearsPendingWorkAndSuspension()
            print("PASS actual exit cancels pending work; subsequent encounter advances normally")
            try await verifyVictoryWaitSurvivesSuspension()
            print("PASS paused boss defeat preserves death wait and delays narrative transition")
            try verifyClearReportingAfterSave()
            print("PASS clear time reaches its account only after saving and survives a new game")
            print("7 session lifecycle checks passed. SwiftUI cover callbacks and rendered motion require separate UI verification.")
        } catch {
            FileHandle.standardError.write(Data("FAIL \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor
    private static func verifyClearReportingAfterSave() throws {
        var gate = GameProgress.newGame
        gate.furthestCheckpoint = .floor1Descent
        var preparation = GameProgressionController(progress: gate)
        _ = try preparation.travel(to: .floor1Descent)
        for stage in 1...3 { try preparation.approveExpansionStage(stage) }
        gate = preparation.progress
        gate.actOne.run = ActOneRun(elapsedSeconds: 25.32, playerID: "runner")
        let saves = RecoverableLifecycleSaveStore()
        try saves.save(gate)
        let reporter = VerificationClearReporter()
        let game = GameSessionStore(saveStore: saves, achievementReporter: reporter)
        saves.shouldFail = true
        try check(!game.sendChecked(.advanceExpansion) && reporter.scores.isEmpty,
                  "failed finish reached the leaderboard")
        saves.shouldFail = false
        try send(.advanceExpansion, to: game)
        try check(reporter.scores.count == 1 && reporter.scores.first?.0 == 2532
                  && reporter.scores.first?.1 == "runner", "wrong time or account")
        try check(!game.sendChecked(.advanceExpansion) && reporter.scores.count == 1,
                  "duplicate finish reached the leaderboard")
        try check(game.startNewGame(replacingSavedProgress: true)
                  && game.actOneRecords.bestCentiseconds == 2532 && game.currentActOneClear == nil,
                  "new game lost clear history or exposed a stale ending")
        let restored = GameSessionStore(saveStore: saves, achievementReporter: reporter)
        try check(!restored.hasSavedProgress && restored.actOneRecords.hasCleared
                  && reporter.scores.count == 2, "unfinished reporting did not replay on relaunch")
    }

    @MainActor
    private static func verifyTutorialResetPreservesPausedAttack() async throws {
        let store = try makeRecordsBattle()
        try send(.completeTutorial(.recordsBattleBasics), to: store)
        try send(.recordTutorialFailure(.recordsBattle), to: store)
        try send(.finishTurn, to: store)
        store.setCombatPresentationSuspended(true)
        let displayedBattle = store.battleState
        let displayedScene = store.progress.currentScene
        let resolvedBattle = store.session.battleState
        let activeAction = store.currentEnemyActionPresentation

        try send(.resetTutorials, to: store)
        try check(store.isCombatPresentationActive,
                  "tutorial reset discarded the paused combat presentation")
        try check(store.battleState == displayedBattle && store.progress.currentScene == displayedScene,
                  "tutorial reset exposed resolved HP or advanced the displayed scene")
        try check(store.session.battleState == resolvedBattle && store.currentEnemyActionPresentation == activeAction,
                  "tutorial reset changed the resolved battle or current attack")
        try check(store.progress.tutorialProgress == .empty && store.session.progress.tutorialProgress == .empty,
                  "tutorial reset did not update both displayed and canonical tutorial records")
        try check(store.latestEvents == [.progression(.tutorialsReset)],
                  "tutorial reset must publish only its own metadata event")

        // The view automatically starts the guide again after reset. These
        // follow-up commands must not cancel the very attack reset preserved.
        try send(.beginTutorial(sequence: .recordsBattleBasics, step: .battlePlayerHP), to: store)
        try send(.completeTutorialStep(step: .battlePlayerHP, next: .battleTurnAndEnemyHP), to: store)
        try send(.skipTutorial(.recordsBattleBasics), to: store)
        let tutorial = store.session.progress.tutorialProgress
        let sequence = store.eventSequence
        try await Task.sleep(for: .seconds(EnemyAttackTiming.normal.duration + 0.15))
        try check(store.isCombatPresentationActive && store.battleState == displayedBattle,
                  "restarted guide discarded or advanced the paused attack")
        try check(store.progress.tutorialProgress == tutorial && store.eventSequence == sequence,
                  "guide metadata was hidden by the combat snapshot or triggered a stale combat event")
        store.setCombatPresentationSuspended(false)
        try await waitForCompletion(store)
        try check(store.battleState == resolvedBattle && store.battleState?.turnNumber == 2,
                  "resuming after tutorial reset must finish exactly one enemy turn")
        try check(store.progress.tutorialProgress == tutorial,
                  "combat completion reverted the reset tutorial progress")
        let completedSequence = store.eventSequence
        try await Task.sleep(for: .milliseconds(150))
        try check(store.eventSequence == completedSequence, "tutorial reset duplicated attack completion")
    }

    @MainActor
    private static func verifyAttackPauseAndResume() async throws {
        let store = try makeRecordsBattle()
        let startingHP = try value(store.battleState?.player.hp, "missing battle before attack")
        try send(.finishTurn, to: store)
        try check(store.isCombatPresentationActive, "finishTurn did not start a presentation")
        try check(store.session.battleState?.player.hp ?? startingHP < startingHP,
                  "fixture must resolve actual player damage")
        store.setCombatPresentationSuspended(true)
        let pausedBattle = store.battleState
        let pausedProgress = store.progress
        let pausedSequence = store.eventSequence
        let pausedEvents = store.latestEvents
        try await Task.sleep(for: .seconds(EnemyAttackTiming.normal.duration + 0.15))
        try check(store.isCombatPresentationActive, "pause discarded the active presentation")
        try check(store.battleState == pausedBattle && store.progress == pausedProgress,
                  "paused attack changed its displayed HP, phase or progression")
        try check(store.eventSequence == pausedSequence && store.latestEvents == pausedEvents,
                  "paused attack published an impact or recovery event")
        store.setCombatPresentationSuspended(false)
        try await waitForCompletion(store)
        try check(store.battleState == store.session.battleState,
                  "resume did not expose the resolved battle")
        try check(store.battleState?.turnNumber == 2 && store.battleState?.phase == .playerTurn,
                  "resume must finish exactly one enemy turn")
        try check(store.battleState?.player.hp ?? startingHP < startingHP,
                  "resume lost the resolved player damage")
        let completedSequence = store.eventSequence
        try await Task.sleep(for: .milliseconds(150))
        try check(store.eventSequence == completedSequence, "completed attack published stale work")
    }

    @MainActor
    private static func verifyRepeatedPauseBeforeImpact() async throws {
        let store = try makeRecordsBattle()
        store.setCombatPresentationSuspended(true)
        try send(.finishTurn, to: store)
        let initial = store.battleState
        let initialSequence = store.eventSequence
        try await Task.sleep(for: .seconds(EnemyAttackTiming.normal.duration + 0.1))
        try check(store.battleState == initial && store.eventSequence == initialSequence,
                  "an attack started while suspended advanced behind the cover")
        store.setCombatPresentationSuspended(false)
        try await Task.sleep(for: .milliseconds(100))
        store.setCombatPresentationSuspended(true)
        let paused = store.battleState
        let sequence = store.eventSequence
        try await Task.sleep(for: .seconds(EnemyAttackTiming.normal.duration + 0.1))
        try check(store.isCombatPresentationActive && store.battleState == paused,
                  "repeated pause discarded or advanced the attack")
        try check(store.eventSequence == sequence, "repeated pause allowed stale timer events")
        store.setCombatPresentationSuspended(false)
        try await waitForCompletion(store)
        try check(store.battleState?.turnNumber == 2, "repeated resume duplicated the enemy turn")
    }

    @MainActor
    private static func verifyExitClearsPendingWorkAndSuspension() async throws {
        let store = try makeRecordsBattle()
        try send(.finishTurn, to: store)
        store.setCombatPresentationSuspended(true)
        store.endGameplayPresentation()
        try check(!store.isCombatPresentationActive && store.currentEnemyActionPresentation == nil,
                  "actual exit retained active combat presentation state")
        try check(store.battleState == store.session.battleState,
                  "actual exit retained the old displayed snapshot")
        let sequence = store.eventSequence
        try await Task.sleep(for: .seconds(EnemyAttackTiming.normal.duration + 0.1))
        try check(store.eventSequence == sequence, "a cancelled attack published after actual exit")

        // No explicit suspension reset here: actual exit must have done it.
        try send(.restartEncounterFromCheckpoint, to: store)
        try send(.enterRecordsEncounter, to: store)
        try send(.beginRecordsBattle, to: store)
        try send(.startEncounter, to: store)
        try send(.finishTurn, to: store)
        try check(store.isCombatPresentationActive, "new encounter did not start its attack")
        try await waitForCompletion(store)
        try check(store.battleState?.turnNumber == 2 && store.battleState?.phase == .playerTurn,
                  "old suspension leaked into the next encounter")
    }

    @MainActor
    private static func verifyVictoryWaitSurvivesSuspension() async throws {
        let store = try makeRecordsBattle()
        var foundVictory = false
        // Use real casting and combat rules to reach a lethal hit. Only setup actions
        // skip their presentation; the lethal hit retains the actual timer and snapshot.
        for _ in 0..<12 {
            for spellID in [SpellID.riftSeverance, .afterglowErasure] {
                guard store.session.battleState?.phase == .playerTurn else { break }
                let spell = SpellCatalog.spell(spellID)
                try send(.castSpell(spell: spellID,
                                    strokes: spell.glyph.strokes.map { DrawnStroke(points: $0.referencePath) },
                                    inputMethod: .pencil), to: store)
                if store.session.progress.currentScene == .floor9RecordsDefeated {
                    foundVictory = true
                    break
                }
                store.cancelCombatPresentation()
            }
            if foundVictory { break }
            try send(.finishTurn, to: store)
            store.cancelCombatPresentation()
        }
        try check(foundVictory && store.isCombatPresentationActive,
                  "fixture failed to reach a staged lethal hit")
        try await waitUntil("victory impact") { store.battleState?.phase == .victory }
        store.setCombatPresentationSuspended(true)
        let sequence = store.eventSequence
        let progress = store.progress
        let battle = store.battleState
        try check(progress.currentScene == .floor9RecordsBattle,
                  "narrative began before the boss death wait")
        try await Task.sleep(for: .seconds(CombatPresentationTimeline.deathDuration
                                          + CombatPresentationTimeline.defeatSettleDuration + 0.15))
        try check(store.isCombatPresentationActive && store.progress == progress && store.battleState == battle,
                  "paused victory skipped its death wait or narrative boundary")
        try check(store.eventSequence == sequence, "paused victory published completion")
        store.setCombatPresentationSuspended(false)
        try await waitForCompletion(store)
        try check(store.progress.currentScene == .floor9RecordsDefeated,
                  "resumed victory did not enter the defeated narrative")
        try check(store.latestEvents.contains(.encounterWon(.recordsAdministrator)),
                  "resumed victory lost its completion event")
    }

    @MainActor
    private static func verifyFailedNavigationPreservesPausedAttack() async throws {
        for action in ["checkpoint", "new game", "invalid command"] {
            let saves = RecoverableLifecycleSaveStore()
            if action == "checkpoint" {
                var cleared = GameProgress.newGame
                cleared.actOne.records.unlock()
                try saves.save(cleared)
            }
            let store = try makeRecordsBattle(saveStore: saves)
            try send(.finishTurn, to: store)
            store.setCombatPresentationSuspended(true)
            let battle = store.battleState
            let progress = store.progress
            let resolved = store.session.battleState
            let sequence = store.eventSequence
            let saved = saves.progress
            saves.shouldFail = true
            switch action {
            case "checkpoint":
                try check(!store.sendChecked(.travelToCheckpoint(.floor10Start)), "failed travel reported success")
                try check(saves.rejectedSaveCount == 1, "unlocked travel did not reach the failing save")
            case "new game":
                try check(!store.startNewGame(replacingSavedProgress: true), "failed delete reported success")
            default:
                try check(!store.sendChecked(.beginRecordsBattle), "invalid command reported success")
            }
            try check(store.presentedError != nil, "failure must be reported: \(action)")
            try check(store.isCombatPresentationActive, "failed \(action) discarded paused combat")
            try check(store.battleState == battle && store.progress == progress,
                      "failed \(action) exposed resolved HP or advanced the scene")
            try check(store.eventSequence == sequence && saves.progress == saved,
                      "failed \(action) changed events or persistent data")
            try await Task.sleep(for: .milliseconds(150))
            try check(store.battleState == battle && store.eventSequence == sequence,
                      "failed \(action) resumed the suspended attack")
            saves.shouldFail = false
            store.setCombatPresentationSuspended(false)
            try await waitForCompletion(store)
            try check(store.battleState == resolved && store.battleState?.turnNumber == 2,
                      "resuming failed \(action) must complete the original attack once")
        }
    }

    @MainActor
    private static func makeRecordsBattle(saveStore: any GameSaveStore = InMemoryGameSaveStore()) throws -> GameSessionStore {
        let store = GameSessionStore(saveStore: saveStore)
        for command: DemoCommand in [
            .leaveMeetingRoom,
            .learnSpell(.afterglowErasure),
            .completeTraining(spell: .afterglowErasure, grade: .approved),
            .learnSpell(.riftSeverance),
            .completeTraining(spell: .riftSeverance, grade: .approved),
            .approveDescentDoor,
            .enterRecordsBattle,
            .enterRecordsEncounter,
            .beginRecordsBattle,
            .startEncounter
        ] {
            try send(command, to: store)
        }
        try check(store.battleState?.phase == .playerTurn, "fixture must start in player turn")
        return store
    }

    @MainActor
    private static func send(_ command: DemoCommand, to store: GameSessionStore) throws {
        store.send(command)
        if let error = store.presentedError {
            throw VerificationFailure(description: "command failed: \(error.title): \(error.message)")
        }
    }

    @MainActor
    private static func waitForCompletion(_ store: GameSessionStore) async throws {
        do {
            try await waitUntil("combat completion") { !store.isCombatPresentationActive }
        } catch {
            let internalClock = Mirror(reflecting: store).children.filter {
                ["combatPresentationSuspended", "nextCombatStepDelay", "pendingCombatSteps"].contains($0.label ?? "")
            }.map { "\($0.label ?? "?")=\($0.value)" }.joined(separator: "; ")
            throw VerificationFailure(description: "\(error); sequence=\(store.eventSequence), "
                + "displayed=\(String(describing: store.battleState?.phase)), "
                + "canonical=\(String(describing: store.session.battleState?.phase)); \(internalClock)")
        }
    }

    @MainActor
    private static func waitUntil(_ label: String, condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition() {
            try check(ContinuousClock.now < deadline, "timed out waiting for \(label)")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw VerificationFailure(description: message) }
    }

    private static func value<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw VerificationFailure(description: message) }
        return value
    }
}

@MainActor
private final class VerificationClearReporter: GameAchievementReporting {
    var scores: [(Int, String)] = []
    let leaderboardPlayerID: String? = "runner"
    func submit(_ updates: [GameAchievementUpdate], learnedSpells: Set<SpellID>) {}
    func submitActOneClearTime(_ centiseconds: Int, for playerID: String) {
        scores.append((centiseconds, playerID))
    }
}

private final class RecoverableLifecycleSaveStore: GameSaveStore {
    struct Failure: Error {}
    var progress: GameProgress?
    var shouldFail = false
    private(set) var rejectedSaveCount = 0
    func load() throws -> GameProgress? { progress }
    func save(_ progress: GameProgress) throws {
        if shouldFail {
            rejectedSaveCount += 1
            throw Failure()
        }
        self.progress = progress
    }
    func delete() throws {
        if shouldFail { throw Failure() }
        progress = nil
    }
}
