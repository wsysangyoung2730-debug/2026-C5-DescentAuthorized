import XCTest
@testable import DescentAuthorizedCore

final class NarrativeCompletionTests: XCTestCase {
    func testDefeatedDialogueRetriesFailedSaveWithoutAdvancingTwice() throws {
        var cases: [(String, GameProgress, DemoCommand)] = []
        for (checkpoint, command): (CheckpointID, DemoCommand) in [
            (.recordsDefeated, .continueAfterRecordsDefeat),
            (.residualDefeated, .continueAfterResidualDefeat),
            (.observationDefeated, .continueAfterAdministratorDefeat)
        ] {
            cases.append((checkpoint.rawValue, try progress(at: checkpoint), command))
        }
        // Include both lower-floor residuals, plus the final boss -> final record.
        for floor in 1...7 {
            for stage: ExpansionStage in [.residualDefeated, .bossDefeated] {
                for residualIndex in 0..<(stage == .residualDefeated && floor <= 4 ? 2 : 1) {
                    var seed = try progress(at: CheckpointID(rawValue: "floor\(floor)BossEncounter")!)
                    seed.expansion = ExpansionProgress(floorNumber: floor, stage: stage,
                                                       residualIndex: residualIndex)
                    cases.append(("\(floor)-\(stage)-\(residualIndex)", seed, .advanceExpansion))
                }
            }
        }
        XCTAssertEqual(cases.count, 21)
        for (name, seed, command) in cases {
            try GameProgressValidator().validate(seed)
            let saves = NarrativeFailingSaveStore(progress: seed)
            var coordinator = try GameSessionCoordinator(saveStore: saves)
            var completion = NarrativeCompletion()
            let before = coordinator.session.progress
            func advance() -> Bool {
                do { _ = try coordinator.execute(command); return true }
                catch { return false }
            }
            XCTAssertFalse(completion.finish(using: advance), name)
            XCTAssertFalse(completion.hasFinished, name)
            XCTAssertEqual(coordinator.session.progress, before, name)
            XCTAssertEqual(saves.progress, seed, name)
            XCTAssertEqual(saves.attempts, 1, name)

            saves.shouldFail = false
            XCTAssertTrue(completion.finish(using: advance), name)
            XCTAssertTrue(completion.hasFinished, name)
            XCTAssertNotEqual(coordinator.session.progress, before, name)
            XCTAssertEqual(saves.progress, coordinator.session.progress, name)
            try GameProgressValidator().validate(coordinator.session.progress)
            let after = coordinator.session.progress
            XCTAssertTrue(completion.finish(using: advance), name)
            XCTAssertEqual(saves.attempts, 2, name)
            XCTAssertEqual(coordinator.session.progress, after, name)
            XCTAssertEqual(try GameSessionCoordinator(saveStore: saves).session.progress, after, name)
        }
    }

    private func progress(at checkpoint: CheckpointID) throws -> GameProgress {
        var seed = GameProgress.newGame
        seed.furthestCheckpoint = .towerHandoffComplete
        var controller = GameProgressionController(progress: seed)
        _ = try controller.travel(to: checkpoint)
        return controller.progress
    }
}

private final class NarrativeFailingSaveStore: GameSaveStore {
    struct Failure: Error {}
    var progress: GameProgress?
    var shouldFail = true
    var attempts = 0
    init(progress: GameProgress) { self.progress = progress }
    func load() throws -> GameProgress? { progress }
    func save(_ progress: GameProgress) throws {
        attempts += 1
        if shouldFail { throw Failure() }
        self.progress = progress
    }
    func delete() throws { progress = nil }
}
