import XCTest
@testable import DescentAuthorizedCore

final class RewardSelectionPersistenceTests: XCTestCase {
    // Cover the legacy rooms, expansion boss rewards, and the separate lower
    // floor record/boss offers through their real progression checkpoints.
    private let rewardCheckpoints: [CheckpointID] = [
        .recordsDefeated, .observationDefeated,
        .floor7Reward, .floor6Reward, .floor5Reward,
        .floor4RecordReward, .floor4Reward,
        .floor3RecordReward, .floor3Reward, .floor2Reward
    ]

    func testSelectionSaveFailureCanRetryWithoutGrantingOrSelectingTwice() throws {
        for checkpoint in rewardCheckpoints {
            let progress = try rewardProgress(at: checkpoint)
            let store = RecoverableRewardSaveStore(progress: progress)
            var coordinator = try GameSessionCoordinator(saveStore: store)
            let offers = coordinator.session.progress.currentRewardCandidates
            let candidate = try XCTUnwrap(offers.first, checkpoint.rawValue)
            let before = coordinator.session.progress
            let savedBefore = try store.load()

            store.shouldFail = true
            XCTAssertThrowsError(try coordinator.execute(.selectReward(candidate.id)), checkpoint.rawValue)
            XCTAssertEqual(coordinator.session.progress, before, checkpoint.rawValue)
            XCTAssertEqual(try store.load(), savedBefore, checkpoint.rawValue)
            XCTAssertFalse(offers.contains { coordinator.session.progress.selectedRewardIDs.contains($0.id) })

            store.shouldFail = false
            let events = try coordinator.execute(.selectReward(candidate.id))
            XCTAssertTrue(events.contains(.progression(.rewardSelected(
                candidateID: candidate.id, spell: candidate.resolvedSpell
            ))))
            XCTAssertEqual(coordinator.session.progress.learnedSpells, before.learnedSpells)
            XCTAssertEqual(coordinator.session.progress.completedTrainingSpells, before.completedTrainingSpells)
            XCTAssertEqual(store.successfulWrites, 1)

            // Recreating the real session restores the pending lesson instead
            // of permitting a second receipt, even for a different card.
            var restored = try GameSessionCoordinator(saveStore: store)
            XCTAssertEqual(restored.session.progress, coordinator.session.progress)
            for offer in offers {
                XCTAssertThrowsError(try restored.execute(.selectReward(offer.id))) { error in
                    XCTAssertEqual(error as? ProgressionError, .rewardAlreadySelected)
                }
            }
            XCTAssertEqual(store.successfulWrites, 1)
            XCTAssertEqual(restored.session.progress.selectedRewardIDs.filter { $0 == candidate.id }.count, 1)
            try GameProgressValidator().validate(restored.session.progress)
        }
    }

    func testLearningSaveFailureKeepsSelectedLessonAndRetryCompletesOnlyOnce() throws {
        for checkpoint in rewardCheckpoints {
            let store = RecoverableRewardSaveStore(progress: try rewardProgress(at: checkpoint))
            var coordinator = try GameSessionCoordinator(saveStore: store)
            let candidate = try XCTUnwrap(coordinator.session.progress.currentRewardCandidates.first)
            _ = try coordinator.execute(.selectReward(candidate.id))
            let selectedProgress = coordinator.session.progress

            store.shouldFail = true
            let completion = DemoCommand.completeRewardLearning(candidateID: candidate.id, grade: .perfect)
            XCTAssertThrowsError(try coordinator.execute(completion), checkpoint.rawValue)
            XCTAssertEqual(coordinator.session.progress, selectedProgress, checkpoint.rawValue)
            XCTAssertEqual(try store.load(), selectedProgress, checkpoint.rawValue)
            XCTAssertEqual(store.successfulWrites, 1)

            store.shouldFail = false
            let events = try coordinator.execute(completion)
            let spell = RewardCatalog.learningSpell(for: candidate)
            XCTAssertTrue(events.contains(.progression(.trainingCompleted(spell: spell, grade: .perfect))))
            XCTAssertTrue(coordinator.session.progress.completedTrainingSpells.contains(spell))
            XCTAssertTrue(coordinator.session.progress.learnedSpells.contains(spell))
            XCTAssertEqual(store.successfulWrites, 2)
            let completedProgress = coordinator.session.progress

            XCTAssertThrowsError(try coordinator.execute(completion))
            XCTAssertEqual(coordinator.session.progress, completedProgress)
            XCTAssertEqual(store.successfulWrites, 2)
            let restored = try GameSessionCoordinator(saveStore: store)
            XCTAssertEqual(restored.session.progress, completedProgress)
            try GameProgressValidator().validate(restored.session.progress)
        }
    }

    private func rewardProgress(at checkpoint: CheckpointID) throws -> GameProgress {
        var seed = GameProgress.newGame
        seed.furthestCheckpoint = checkpoint
        var progression = GameProgressionController(progress: seed)
        _ = try progression.travel(to: checkpoint)
        if checkpoint == .recordsDefeated {
            _ = try progression.continueAfterRecordsDefeat()
        } else if checkpoint == .observationDefeated {
            _ = try progression.continueAfterAdministratorDefeat()
        }
        try GameProgressValidator().validate(progression.progress)
        return progression.progress
    }
}

private final class RecoverableRewardSaveStore: GameSaveStore {
    struct SaveFailure: Error {}
    private var progress: GameProgress?
    var shouldFail = false
    private(set) var successfulWrites = 0

    init(progress: GameProgress) { self.progress = progress }
    func load() throws -> GameProgress? { progress }
    func save(_ progress: GameProgress) throws {
        if shouldFail { throw SaveFailure() }
        self.progress = progress
        successfulWrites += 1
    }
    func delete() throws { progress = nil }
}
