import XCTest
@testable import DescentAuthorizedCore

final class ActOneRecordsTests: XCTestCase {
    func testMeasuresOnlyPlayableIntervalsAcrossCommandsPauseAndRestore() throws {
        let store = InMemoryGameSaveStore()
        var game = try GameSessionCoordinator(saveStore: store)
        try game.setActOneTimerActive(false, playerID: nil, at: 10)
        XCTAssertNil(try store.load())
        try game.setActOneTimerActive(true, playerID: "A", at: 20)
        let id = try XCTUnwrap(game.session.progress.actOne.run).id
        try game.setActOneTimerActive(true, playerID: "A", at: 22)
        try game.execute(.leaveMeetingRoom, at: 25)
        try game.setActOneTimerActive(false, playerID: "A", at: 27.25)
        try game.setActOneTimerActive(false, playerID: "A", at: 30)
        try game.saveCurrentProgress(at: 40)
        XCTAssertEqual(try store.load()?.actOne.run?.elapsedSeconds, 7.25)

        game = try GameSessionCoordinator(saveStore: store)
        try game.setActOneTimerActive(true, playerID: "A", at: 200)
        try game.setActOneTimerActive(false, playerID: nil, at: 203)
        let restored = try XCTUnwrap(try store.load()?.actOne.run)
        XCTAssertEqual(restored.id, id)
        XCTAssertEqual(restored.playerID, "A")
        XCTAssertEqual(restored.elapsedSeconds, 10.25)
    }

    func testFinishCommitsOnceAndNewGamePreservesFirstBestTiesAndImprovements() throws {
        let store = InMemoryGameSaveStore()
        var game = try GameSessionCoordinator(saveStore: store)
        for (index, seconds) in [123.45, 123.451, 130, 100.25].enumerated() {
            try game.replaceWithNewGame()
            XCTAssertFalse(game.hasSavedProgress)
            if index > 0 {
                game = try GameSessionCoordinator(saveStore: store)
                XCTAssertTrue(game.session.progress.actOneRecords.hasCleared)
                XCTAssertFalse(game.hasSavedProgress)
            }
            try game.setActOneTimerActive(true, playerID: "A", at: 0)
            try game.setActOneTimerActive(false, playerID: "A", at: seconds)
            var gate = try at(.floor1Descent)
            gate.actOne = game.session.progress.actOne
            try store.save(gate)
            game = try GameSessionCoordinator(saveStore: store)
            XCTAssertNil(game.session.progress.currentActOneClear)
            for stage in 1...3 { try game.execute(.approveExpansionStage(stage), at: 300) }
            XCTAssertNil(game.session.progress.currentActOneClear)
            try game.execute(.advanceExpansion, at: 302)
            let clear = try XCTUnwrap(game.session.progress.currentActOneClear)
            XCTAssertEqual(clear.centiseconds, [12345, 12345, 13000, 10025][index])
            XCTAssertEqual(clear.previousBestCentiseconds, index == 0 ? nil : 12345)
            XCTAssertEqual(clear.isPersonalBest, index == 3)
            XCTAssertEqual(clear.playerID, "A")
            XCTAssertEqual(game.session.progress.actOneRecords.bestCentiseconds, index == 3 ? 10025 : 12345)
            XCTAssertThrowsError(try game.execute(.advanceExpansion, at: 305))
            game = try GameSessionCoordinator(saveStore: store)
            XCTAssertEqual(game.session.progress.currentActOneClear, clear)
            let encoded = try JSONEncoder().encode(game.session.progress)
            XCTAssertEqual(try JSONDecoder().decode(GameProgress.self, from: encoded).actOne, game.session.progress.actOne)
        }
    }

    func testLegacyFinishAndEarlierCheckpointUnlockWithoutCreatingARank() throws {
        var legacy = try at(.floor1Descent)
        let store = InMemoryGameSaveStore(progress: legacy)
        var game = try GameSessionCoordinator(saveStore: store)
        for stage in 1...3 { try game.execute(.approveExpansionStage(stage)) }
        try game.execute(.advanceExpansion)
        XCTAssertTrue(game.session.progress.actOneRecords.hasCleared)
        XCTAssertNil(game.session.progress.currentActOneClear)
        XCTAssertNil(game.session.progress.actOneRecords.bestCentiseconds)

        legacy.furthestCheckpoint = .towerHandoffComplete
        try store.save(legacy)
        game = try GameSessionCoordinator(saveStore: store)
        XCTAssertTrue(game.session.progress.actOneRecords.hasCleared)
        try game.replaceWithNewGame()
        XCTAssertTrue(try XCTUnwrap(try store.load()).actOneRecords.hasCleared)
        XCTAssertNil(game.session.progress.actOneRecords.lastClear)
    }

    func testCheckpointTravelInvalidatesRunButRejectedTravelAndRetryPreserveIt() throws {
        var seed = try at(.recordsBattle)
        seed.actOne.run = ActOneRun(elapsedSeconds: 10, playerID: "A")
        let store = InMemoryGameSaveStore(progress: seed)
        var game = try GameSessionCoordinator(saveStore: store)
        try game.setActOneTimerActive(true, playerID: "A", at: 10)
        XCTAssertThrowsError(try game.execute(.travelToCheckpoint(.towerHandoffComplete), at: 12))
        for command: DemoCommand in [.enterRecordsEncounter, .beginRecordsBattle, .startEncounter] {
            try game.execute(command, at: 14)
        }
        try game.execute(.restartEncounterFromCheckpoint, at: 15)
        try game.setActOneTimerActive(false, playerID: "A", at: 16)
        XCTAssertEqual(game.session.progress.actOne.run?.elapsedSeconds, 16)
        XCTAssertEqual(game.session.progress.actOne.run?.id, seed.actOne.run?.id)
        try game.execute(.travelToCheckpoint(.floor10Start), at: 17)
        try game.setActOneTimerActive(true, playerID: "A", at: 20)
        XCTAssertNil(try store.load()?.actOne.run)
    }

    func testAnonymousAndMixedAccountRunsStayLocalWhileOfflineOwnerIsPreserved() throws {
        for (start, end): (String?, String?) in [(nil, "B"), ("A", "B"), ("A", nil)] {
            let store = InMemoryGameSaveStore()
            var game = try GameSessionCoordinator(saveStore: store)
            try game.setActOneTimerActive(true, playerID: start, at: 20)
            try game.execute(.leaveMeetingRoom, playerID: end, at: 25)
            try game.setActOneTimerActive(false, playerID: end, at: 26)
            XCTAssertEqual(game.session.progress.actOne.run?.elapsedSeconds, 6)
            XCTAssertEqual(game.session.progress.actOne.run?.playerID, end == nil ? start : nil)
        }
    }

    func testFailedPauseAndFinishNeverPublishAnUnsavedRecordOrCountInactiveTime() throws {
        var gate = try at(.floor1Descent)
        gate.actOne.run = ActOneRun(elapsedSeconds: 34, playerID: "A")
        let store = FailableActOneSaveStore(progress: gate)
        var game = try GameSessionCoordinator(saveStore: store)
        for stage in 1...3 { try game.execute(.approveExpansionStage(stage), at: 0) }
        try game.setActOneTimerActive(true, playerID: "A", at: 10)
        store.reject = true
        XCTAssertThrowsError(try game.setActOneTimerActive(false, playerID: "A", at: 12.25))
        XCTAssertThrowsError(try game.execute(.advanceExpansion, at: 100))
        XCTAssertNil(game.session.progress.currentActOneClear)
        XCTAssertNil(store.progress.currentActOneClear)
        store.reject = false
        try game.execute(.advanceExpansion, at: 105)
        XCTAssertEqual(store.progress.currentActOneClear?.centiseconds, 3625)
        XCTAssertEqual(store.progress.currentActOneClear, game.session.progress.currentActOneClear)
    }

    private func at(_ checkpoint: CheckpointID) throws -> GameProgress {
        var seed = GameProgress.newGame
        seed.furthestCheckpoint = checkpoint
        var game = GameProgressionController(progress: seed)
        _ = try game.travel(to: checkpoint)
        return game.progress
    }
}

private final class FailableActOneSaveStore: GameSaveStore {
    struct Failure: Error {}
    var progress: GameProgress
    var reject = false
    init(progress: GameProgress) { self.progress = progress }
    func load() throws -> GameProgress? { progress }
    func save(_ progress: GameProgress) throws {
        if reject { throw Failure() }
        self.progress = progress
    }
    func delete() throws { progress = .newGame }
}
