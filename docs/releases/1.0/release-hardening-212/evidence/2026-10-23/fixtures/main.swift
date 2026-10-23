import Foundation

let directory = URL(fileURLWithPath: "/tmp/c5-release-20261023-fixtures", isDirectory: true)
func checkpointProgress(_ checkpoint: CheckpointID) throws -> GameProgress {
    var seed = GameProgress.newGame
    seed.furthestCheckpoint = checkpoint
    var controller = GameProgressionController(progress: seed)
    _ = try controller.travel(to: checkpoint)
    return controller.progress
}
@discardableResult
func saveFixture(_ source: GameProgress, file: String) throws -> GameProgress {
    // Session initialization records remembered checkpoint reward choices. Travel
    // reconstructs rewards, so normalize using that production initializer first.
    let progress = GameProgressionController(progress: source).progress
    try GameProgressValidator().validate(progress)
    let store = FileGameSaveStore(fileURL: directory.appendingPathComponent(file))
    try store.save(progress)
    let loaded = try store.load()!
    precondition(loaded == progress)
    let restored = try GameSessionCoordinator(saveStore: store)
    let actual = restored.session.progress
    precondition(restored.hasSavedProgress)
    precondition(actual == progress, "Restore normalization unexpectedly changed the fixture")
    print("PASS \(file): floor=\(actual.displayedFloorNumber), scene=\(actual.currentScene.rawValue), checkpoint=\(actual.checkpoint.rawValue), HP=\(actual.playerHP), stage=\(actual.expansion?.stage.rawValue ?? "legacy"), descentStage=\(actual.expansion?.descentStage ?? 0), learned=\(actual.learnedSpells.count), defeated=\(actual.defeatedEnemies.count), rewards=\(actual.selectedRewardIDs.count), loadoutIssues=\(actual.loadoutIssues.count)")
    return actual
}

let floor1 = try saveFixture(checkpointProgress(.floor1BossEncounter), file: "floor01-boss-preparation.json")
var boss = try GameSessionCoordinator(saveStore: InMemoryGameSaveStore(progress: floor1))
try boss.execute(.beginPreparedLowerBattle)
precondition(boss.session.progress.expansion?.stage == .bossEncounter)
try boss.execute(.advanceExpansion)
precondition(boss.session.progress.expansion?.stage == .bossBattle)
try boss.execute(.startEncounter)
precondition(boss.session.battleState?.phase == .playerTurn)
print("PASS floor01 normal preparation -> bossEncounter -> bossBattle -> playerTurn")

let floor5 = try saveFixture(checkpointProgress(.floor5SealedDoor), file: "floor05-middle-gate.json")
var middleGate = try GameSessionCoordinator(saveStore: InMemoryGameSaveStore(progress: floor5))
try middleGate.execute(.releaseExpansionSeal(.perfect))
precondition(middleGate.session.progress.expansion?.stage == .bossPreparation)
print("PASS floor05 valid seal -> bossPreparation")

let floor7 = try saveFixture(checkpointProgress(.floor7Descent), file: "floor07-descent.json")
var descent7 = try GameSessionCoordinator(saveStore: InMemoryGameSaveStore(progress: floor7))
try descent7.execute(.approveExpansionStage(1))
try descent7.execute(.approveExpansionStage(2))
try descent7.execute(.advanceExpansion)
precondition(descent7.session.progress.expansion?.floorNumber == 6)
precondition(descent7.session.progress.expansion?.stage == .entrance)
print("PASS floor07 two approvals -> floor06 entrance; failed input is UI-only and unlimited for floor7")

var descent8 = try GameSessionCoordinator(saveStore: InMemoryGameSaveStore(progress: checkpointProgress(.observationDefeated)))
try descent8.execute(.continueAfterAdministratorDefeat)
let reward = RewardCatalog.candidates(for: .floor8).first!
try descent8.execute(.selectReward(reward.id))
try descent8.execute(.completeRewardLearning(candidateID: reward.id, grade: .perfect))
precondition(descent8.session.progress.currentScene == .floor8DescentDoor)
let floor8 = try saveFixture(descent8.session.progress, file: "floor08-descent-entrance.json")
var restored8 = try GameSessionCoordinator(saveStore: InMemoryGameSaveStore(progress: floor8))
try restored8.execute(.approveDescentDoor)
precondition(restored8.session.progress.expansion?.floorNumber == 7)
precondition(restored8.session.progress.expansion?.stage == .entrance)
print("PASS floor08 approval -> floor07 entrance")
