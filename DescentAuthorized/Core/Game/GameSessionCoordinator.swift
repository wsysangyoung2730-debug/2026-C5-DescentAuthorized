import Foundation

struct GameSessionCoordinator {
    private(set) var session: DemoGameSession
    private(set) var hasSavedProgress: Bool

    private let saveStore: any GameSaveStore
    private let progressValidator: GameProgressValidator
    private var canBeginActOneRun: Bool
    private var activeSince: TimeInterval?
    // Keep an already stopped interval if saving fails, without charging time spent paused.
    private var uncommittedSeconds: TimeInterval = 0

    init(
        saveStore: any GameSaveStore,
        restoreFromStore: Bool = true,
        progressValidator: GameProgressValidator = GameProgressValidator()
    ) throws {
        self.saveStore = saveStore
        self.progressValidator = progressValidator
        if restoreFromStore, let progress = try saveStore.load() {
            try progressValidator.validate(progress)
            session = DemoGameSession(progress: progress)
            hasSavedProgress = progress.hasResumableProgress
            canBeginActOneRun = !hasSavedProgress
        } else {
            session = DemoGameSession()
            hasSavedProgress = false
            canBeginActOneRun = true
        }
    }

    mutating func setActOneTimerActive(
        _ active: Bool, playerID: String?, at now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) throws {
        guard session.progress.expansion?.isComplete != true else { return }
        var state = session.progress.actOne
        if active, state.run == nil, canBeginActOneRun,
           session.progress.currentScene == .floor10MeetingRoom {
            state.run = ActOneRun(playerID: playerID)
        }
        guard state.run != nil else { return }
        if !active, let start = activeSince {
            uncommittedSeconds += max(0, now - start)
            activeSince = nil
        }
        state = measured(state, at: now, playerID: playerID)
        // Resuming an existing run requires no disk write. Repeated active notifications
        // also leave its monotonic interval untouched.
        if (!active || activeSince == nil || state.run?.playerID != session.progress.actOne.run?.playerID),
           state != session.progress.actOne {
            var candidate = session
            candidate.updateActOne(state)
            try commit(candidate, at: now)
        }
        canBeginActOneRun = false
        if active, activeSince == nil { activeSince = now }
    }

    @discardableResult
    mutating func execute(
        _ command: DemoCommand, playerID: String? = nil,
        at now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) throws -> [DemoSessionEvent] {
        var updated = session
        let previous = session.progress
        let events = try updated.handle(command)
        var state = previous.actOne
        let isCheckpointTravel: Bool
        if case .travelToCheckpoint = command { isCheckpointTravel = true } else { isCheckpointTravel = false }
        let didFinish = updated.progress.expansion?.isComplete == true && previous.expansion?.isComplete != true
        let ownerChanged = playerID != nil && state.run?.playerID != nil && playerID != state.run?.playerID
        if updated.progress != previous || isCheckpointTravel && state.run != nil || ownerChanged {
            state = measured(state, at: now, playerID: playerID)
            if isCheckpointTravel { state.run = nil }
            if didFinish, !isCheckpointTravel { state.records.finish(state.run) }
            updated.updateActOne(state)
            try commit(updated, at: now)
        } else {
            session = updated
        }
        if isCheckpointTravel || didFinish {
            activeSince = nil
            canBeginActOneRun = false
        }
        return events
    }

    mutating func replaceWithNewGame() throws {
        let records = session.progress.actOneRecords
        var fresh = GameProgress.newGame
        fresh.actOne.records = records
        if records.hasCleared {
            try saveStore.save(fresh)
        } else {
            try saveStore.delete()
        }
        session = DemoGameSession(progress: fresh)
        hasSavedProgress = false
        activeSince = nil
        uncommittedSeconds = 0
        canBeginActOneRun = true
    }

    mutating func saveCurrentProgress(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) throws {
        var updated = session
        updated.updateActOne(measured(session.progress.actOne, at: now, playerID: nil))
        try progressValidator.validate(updated.progress)
        try commit(updated, at: now)
    }

    private func measured(_ state: ActOneProgress, at now: TimeInterval, playerID: String?) -> ActOneProgress {
        var result = state
        guard var run = result.run else { return result }
        run.elapsedSeconds += uncommittedSeconds + (activeSince.map { max(0, now - $0) } ?? 0)
        if let playerID, run.playerID != playerID {
            // Anonymous runs and runs played across accounts remain local.
            run.playerID = nil
        }
        result.run = run
        return result
    }

    private mutating func commit(_ updated: DemoGameSession, at now: TimeInterval) throws {
        try saveStore.save(updated.progress)
        session = updated
        hasSavedProgress = updated.progress.hasResumableProgress
        uncommittedSeconds = 0
        if activeSince != nil { activeSince = now }
    }
}
