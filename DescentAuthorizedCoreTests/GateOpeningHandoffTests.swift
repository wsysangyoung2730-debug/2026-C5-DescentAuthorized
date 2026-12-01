import XCTest
@testable import DescentAuthorizedCore

final class GateOpeningHandoffTests: XCTestCase {
    func testFailedSaveKeepsApprovalAndRetryPersistsEachGateExactlyOnce() throws {
        let checkpoints: [CheckpointID] = [
            .residualDefeated,
            .floor7SealedDoor, .floor6SealedDoor, .floor5SealedDoor,
            .floor4ResidualGate, .floor4SealedDoor,
            .floor3ResidualGate, .floor3SealedDoor,
            .floor2ResidualGate, .floor2SealedDoor,
            .floor1ResidualGate, .floor1SealedDoor
        ]
        for checkpoint in checkpoints {
            let progress = try gateProgress(at: checkpoint)
            let store = RecoverableGateSaveStore(progress: progress)
            var coordinator = try GameSessionCoordinator(saveStore: store)
            let before = coordinator.session.progress
            let savedBefore = store.progress
            let isObservationDoor = checkpoint == .residualDefeated
            let expectedExpansionStage: ExpansionStage = before.expansion?.stage == .residualGate
                ? .residualInvestigation : .bossPreparation
            var handoff = GateOpeningHandoff<CastingGrade>()
            handoff.approve(.perfect)
            handoff.advancePresentation()
            handoff.advancePresentation()
            handoff.advancePresentation()

            func save(_ grade: CastingGrade) -> Bool {
                do {
                    let events = try coordinator.execute(isObservationDoor
                        ? .releaseObservationDoor : .releaseExpansionSeal(grade))
                    XCTAssertFalse(events.isEmpty)
                    return true
                } catch {
                    XCTAssertTrue(error is RecoverableGateSaveStore.SaveFailure)
                    return false
                }
            }

            XCTAssertFalse(handoff.commit(using: save), checkpoint.rawValue)
            XCTAssertTrue(handoff.canRetry, "The same retry panel must be reachable at \(checkpoint)")
            XCTAssertFalse(handoff.isLoading, "Save failure must leave the loading screen")
            XCTAssertEqual(handoff.pendingSubmission, .perfect, "Approved glyph must survive the failed save")
            XCTAssertEqual(coordinator.session.progress, before)
            XCTAssertEqual(store.progress, savedBefore)
            XCTAssertEqual(store.saveAttempts, 1)

            // A settings/task restart alone must not retry a failed write.
            XCTAssertFalse(handoff.commit(using: save))
            XCTAssertEqual(store.saveAttempts, 1)
            store.shouldFail = false
            handoff.advancePresentation() // Explicit retry button.
            XCTAssertTrue(handoff.commit(using: save), checkpoint.rawValue)
            XCTAssertEqual(handoff.stage, .finished)
            XCTAssertNil(handoff.pendingSubmission)
            XCTAssertFalse(handoff.canRetry)
            XCTAssertEqual(store.saveAttempts, 2)
            XCTAssertEqual(store.progress, coordinator.session.progress)
            if isObservationDoor {
                XCTAssertEqual(coordinator.session.progress.currentScene, .floor8AdministratorPreparation)
            } else {
                XCTAssertEqual(coordinator.session.progress.expansion?.stage, expectedExpansionStage)
            }

            // A repeated completion must neither save twice nor apply mastery twice.
            let after = coordinator.session.progress
            XCTAssertFalse(handoff.commit(using: save))
            XCTAssertEqual(store.saveAttempts, 2)
            XCTAssertEqual(coordinator.session.progress, after)
        }
    }

    func testLeavingAnInterruptedOpeningDiscardsOnlyThatPendingSubmission() {
        var handoff = GateOpeningHandoff<Int>()
        handoff.approve(1)
        handoff.advancePresentation()
        handoff.reset()
        var committed: [Int] = []
        XCTAssertFalse(handoff.commit { committed.append($0); return true })
        XCTAssertFalse(handoff.isOpening)
        XCTAssertFalse(handoff.isLoading)
        XCTAssertNil(handoff.pendingSubmission)

        handoff.approve(2)
        for _ in 0..<3 { handoff.advancePresentation() }
        XCTAssertTrue(handoff.commit { committed.append($0); return true })
        XCTAssertEqual(committed, [2])
    }

    func testOpeningAndPreviewDoNotPersistBeforeHandoff() {
        var handoff = GateOpeningHandoff<Int>()
        handoff.approve(42)
        var saves = 0
        for _ in 0..<3 {
            XCTAssertFalse(handoff.commit { _ in saves += 1; return true })
            XCTAssertEqual(handoff.pendingSubmission, 42)
            handoff.advancePresentation()
        }
        XCTAssertEqual(saves, 0)
        XCTAssertTrue(handoff.commit { _ in saves += 1; return true })
        XCTAssertEqual(saves, 1)
    }

    private func gateProgress(at checkpoint: CheckpointID) throws -> GameProgress {
        var seed = GameProgress.newGame
        seed.furthestCheckpoint = checkpoint
        var progression = GameProgressionController(progress: seed)
        _ = try progression.travel(to: checkpoint)
        if checkpoint == .residualDefeated {
            _ = try progression.continueAfterResidualDefeat()
            _ = try progression.completeScrollLearning(spell: .sealRelease, grade: .perfect)
        }
        try GameProgressValidator().validate(progression.progress)
        return progression.progress
    }
}

private final class RecoverableGateSaveStore: GameSaveStore {
    struct SaveFailure: Error {}
    var progress: GameProgress?
    var shouldFail = true
    private(set) var saveAttempts = 0

    init(progress: GameProgress) { self.progress = progress }
    func load() throws -> GameProgress? { progress }
    func save(_ progress: GameProgress) throws {
        saveAttempts += 1
        if shouldFail { throw SaveFailure() }
        self.progress = progress
    }
    func delete() throws { progress = nil }
}
