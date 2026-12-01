import Foundation

enum GameProgressValidationError: Error, Equatable, Sendable {
    case unsupportedVersion(Int)
    case invalidPlayerHP(Int)
    case floorSceneMismatch(floor: FloorID, scene: SceneID)
    case checkpointSceneMismatch(checkpoint: CheckpointID, scene: SceneID)
    case missingRequirement(String)
    case unknownReward(String)
    case duplicateReward(String)
    case invalidMastery(SpellID)
    case invalidTutorialState(String)
    case completionStateMismatch
    case invalidExpansionState(String)
}

struct GameProgressValidator: Sendable {
    let supportedSaveVersion: Int

    init(supportedSaveVersion: Int = GameProgress.newGame.saveVersion) {
        self.supportedSaveVersion = supportedSaveVersion
    }

    func validate(_ progress: GameProgress) throws {
        guard (1...supportedSaveVersion).contains(progress.saveVersion) else {
            throw GameProgressValidationError.unsupportedVersion(progress.saveVersion)
        }
        guard (1...GameProgressionController.maximumPlayerHP).contains(progress.playerHP) else {
            throw GameProgressValidationError.invalidPlayerHP(progress.playerHP)
        }

        try validateLocation(progress)
        try validateCollectionIntegrity(progress)
        try validateTutorialState(progress.tutorialProgress)
        try validateProgressionRequirements(progress)
        try validateExpansion(progress)
    }

    private func validateExpansion(_ progress: GameProgress) throws {
        guard let expansion = progress.expansion else { return }
        guard progress.currentScene == .demoComplete,
              progress.checkpoint.expansionDestination != nil,
              progress.isDemoComplete else {
            throw GameProgressValidationError.invalidExpansionState("8층 완료 지점 필요")
        }
        guard expansion.isValid else {
            throw GameProgressValidationError.invalidExpansionState("유효하지 않은 층 또는 진행 단계")
        }
        guard progress.loadoutIssues.isEmpty else {
            throw GameProgressValidationError.invalidExpansionState(
                progress.loadoutIssues.map(\.message).joined(separator: " ")
            )
        }
        guard progress.protectedAttack.map({
            progress.equippedSpells.contains($0) && SpellCatalog.all[$0]?.category == .attack
        }) == true,
              progress.protectedDefense.map({
            progress.equippedSpells.contains($0) && SpellCatalog.all[$0]?.category == .defense
        }) == true else {
            throw GameProgressValidationError.invalidExpansionState("기본 대응 공격·방어 지정 필요")
        }
    }

    private func validateLocation(_ progress: GameProgress) throws {
        guard progress.checkpoint.progressionIndex
            <= progress.furthestCheckpoint.progressionIndex else {
            throw GameProgressValidationError.missingRequirement(
                "current checkpoint must be unlocked"
            )
        }

        let expectedFloor = floor(for: progress.currentScene)
        guard progress.currentFloor == expectedFloor else {
            throw GameProgressValidationError.floorSceneMismatch(
                floor: progress.currentFloor,
                scene: progress.currentScene
            )
        }

        let allowedCheckpoints = checkpoints(for: progress.currentScene)
        guard allowedCheckpoints.contains(progress.checkpoint) else {
            throw GameProgressValidationError.checkpointSceneMismatch(
                checkpoint: progress.checkpoint,
                scene: progress.currentScene
            )
        }

        let isCompletionScene = progress.currentScene == .demoComplete
        guard progress.isDemoComplete == isCompletionScene else {
            throw GameProgressValidationError.completionStateMismatch
        }
    }

    private func validateCollectionIntegrity(_ progress: GameProgress) throws {
        guard progress.completedTrainingSpells.isSubset(of: progress.learnedSpells) else {
            throw GameProgressValidationError.missingRequirement("trained spells must be learned")
        }

        for (spell, mastery) in progress.spellMastery {
            guard progress.learnedSpells.contains(spell),
                  mastery.successfulCasts > 0,
                  mastery.bestGrade != .rejected else {
                throw GameProgressValidationError.invalidMastery(spell)
            }
        }

        let knownRewards = Dictionary(
            uniqueKeysWithValues: RewardCatalog.allCandidates
                .map { ($0.id, $0) }
        )
        var selectedRewards = Set<String>()
        for rewardID in progress.selectedRewardIDs {
            guard knownRewards[rewardID] != nil else {
                throw GameProgressValidationError.unknownReward(rewardID)
            }
            guard selectedRewards.insert(rewardID).inserted else {
                throw GameProgressValidationError.duplicateReward(rewardID)
            }
        }

        for (floor, choice) in progress.checkpointRewardChoices {
            guard RewardCatalog.candidates(forFloorNumber: floor).contains(where: { $0.id == choice }) else {
                throw GameProgressValidationError.unknownReward(choice)
            }
        }

        for (key, offers) in progress.lowerRewardOffers {
            guard let site = ExpansionRewardSite(rawValue: key), offers.count <= 3,
                  Set(offers.map(\.id)).count == offers.count,
                  Set(offers.compactMap(\.resolvedSpell)).count == offers.count,
                  offers.allSatisfy({ candidate in
                      candidate.resolvedSpell.map { RewardCatalog.candidate($0, at: site) == candidate } == true
                  }) else { throw GameProgressValidationError.invalidExpansionState("유효하지 않은 후반 보상 후보") }
            if let choice = progress.lowerRewardChoices[key], !offers.contains(where: { $0.id == choice }) {
                throw GameProgressValidationError.unknownReward(choice)
            }
            if progress.completedLowerRewardSites.contains(key), !offers.isEmpty {
                guard let choice = progress.lowerRewardChoices[key],
                      let spell = offers.first(where: { $0.id == choice })?.resolvedSpell,
                      progress.completedTrainingSpells.contains(spell) else {
                    throw GameProgressValidationError.invalidExpansionState("완료 보상 학습 누락")
                }
            }
            guard progress.selectedRewardIDs.filter({ id in offers.contains(where: { $0.id == id }) }).count <= 1 else {
                throw GameProgressValidationError.duplicateReward(key)
            }
        }

        for floor in 5...9 {
            let floorRewardIDs = Set(RewardCatalog.candidates(forFloorNumber: floor).map(\.id))
            let count = progress.selectedRewardIDs.filter(floorRewardIDs.contains).count
            guard count <= 1 else {
                throw GameProgressValidationError.duplicateReward("floor\(floor)")
            }
        }
    }

    private func validateTutorialState(_ tutorial: TutorialProgress) throws {
        guard tutorial.completedSequences.isDisjoint(with: tutorial.skippedSequences) else {
            throw GameProgressValidationError.invalidTutorialState(
                "completed and skipped sequences must be disjoint"
            )
        }
        guard (tutorial.activeSequence == nil) == (tutorial.activeStep == nil) else {
            throw GameProgressValidationError.invalidTutorialState(
                "active sequence and step must be stored together"
            )
        }
        let replayingBattle = tutorial.activeSequence == .recordsBattleBasics && tutorial.requestedReplay == .recordsBattleBasics
        if let activeSequence = tutorial.activeSequence, !replayingBattle,
           tutorial.completedSequences.contains(activeSequence)
            || tutorial.skippedSequences.contains(activeSequence) {
            throw GameProgressValidationError.invalidTutorialState(
                "finished sequence cannot remain active"
            )
        }
        guard tutorial.failureCounts.values.allSatisfy({ $0 >= 0 }) else {
            throw GameProgressValidationError.invalidTutorialState(
                "failure count cannot be negative"
            )
        }
    }

    private func validateProgressionRequirements(_ progress: GameProgress) throws {
        let scene = progress.currentScene
        let floor10Learned: Set<SpellID> = [.afterglowErasure, .riftSeverance]
        let floor9RewardIDs = Set(RewardCatalog.candidates(for: .floor9).map(\.id))
        let floor8RewardIDs = Set(RewardCatalog.candidates(for: .floor8).map(\.id))

        if ![SceneID.floor10MeetingRoom, .floor10Office].contains(scene) {
            try require(
                progress.learnedSpells.contains(.afterglowErasure),
                "잔광 말소 습득"
            )
        }

        if scene == .floor10GlyphArchive
            || progress.learnedSpells.contains(.riftSeverance) {
            try require(
                progress.completedTrainingSpells.contains(.afterglowErasure),
                "잔광 말소 훈련 완료"
            )
        }

        if scene == .floor10DescentDoor || progress.currentFloor != .floor10 {
            try require(
                progress.learnedSpells.isSuperset(of: floor10Learned)
                    && progress.completedTrainingSpells.isSuperset(of: floor10Learned),
                "10층 공격 주문 훈련 완료"
            )
        }

        if [
            SceneID.floor9RecordsDefeated,
            SceneID.floor9RewardVault,
            .floor9DescentDoor,
            .floor8Antechamber,
            .floor8ProtectionRoom,
            .floor8ResidualPreparation,
            .floor8ResidualEncounter,
            .floor8ResidualBattle,
            .floor8ResidualDefeated,
            .floor8SealedDoor,
            .floor8AdministratorPreparation,
            .floor8AdministratorEncounter,
            .floor8AdministratorBattle,
            .floor8AdministratorDefeated,
            .floor8Reward,
            .floor8DescentDoor,
            .demoComplete
        ].contains(scene) {
            try require(
                progress.defeatedEnemies.contains(.recordsAdministrator),
                "기록 관리자 처치"
            )
        }

        if scene == .floor9DescentDoor || progress.currentFloor.rawValue <= FloorID.floor8.rawValue {
            try require(
                progress.selectedRewardIDs.contains(where: floor9RewardIDs.contains)
                    && RewardCatalog.candidates(for: .floor9).contains { candidate in
                        progress.selectedRewardIDs.contains(candidate.id)
                            && progress.learnedSpells.contains(RewardCatalog.learningSpell(for: candidate))
                    },
                "9층 주문서 선택"
            )
        }

        if [
            SceneID.floor8ResidualPreparation,
            .floor8ResidualEncounter,
            .floor8ResidualBattle,
            .floor8ResidualDefeated,
            .floor8SealedDoor,
            .floor8AdministratorPreparation,
            .floor8AdministratorBattle,
            .floor8Reward,
            .floor8DescentDoor,
            .demoComplete
        ].contains(scene) {
            try require(
                progress.learnedSpells.contains(.basicBarrier)
                    && progress.completedTrainingSpells.contains(.basicBarrier),
                "초급 방벽 훈련 완료"
            )
        }

        if [
            SceneID.floor8ResidualDefeated,
            .floor8SealedDoor,
            .floor8AdministratorPreparation,
            .floor8AdministratorEncounter,
            .floor8AdministratorBattle,
            .floor8AdministratorDefeated,
            .floor8Reward,
            .floor8DescentDoor,
            .demoComplete
        ].contains(scene) {
            try require(
                progress.defeatedEnemies.contains(.observationResidual),
                "관측 잔류체 처치"
            )
        }

        if [
            SceneID.floor8AdministratorEncounter,
            .floor8AdministratorPreparation,
            .floor8AdministratorBattle,
            .floor8AdministratorDefeated,
            .floor8Reward,
            .floor8DescentDoor,
            .demoComplete
        ].contains(scene) {
            try require(
                progress.learnedSpells.contains(.sealRelease),
                "봉인 해제 습득"
            )
        }

        if [
            SceneID.floor8AdministratorDefeated,
            .floor8Reward,
            .floor8DescentDoor,
            .demoComplete
        ].contains(scene) {
            try require(
                progress.defeatedEnemies.contains(.observationAdministrator),
                "관측 관리자 처치"
            )
        }

        if [SceneID.floor8DescentDoor, .demoComplete].contains(scene) {
            try require(
                progress.selectedRewardIDs.contains(where: floor8RewardIDs.contains),
                "8층 주문서 선택"
            )
        }

        if progress.defeatedEnemies.contains(.observationResidual) {
            try require(
                progress.defeatedEnemies.contains(.recordsAdministrator),
                "9층 선행 전투 완료"
            )
        }
        if progress.defeatedEnemies.contains(.observationAdministrator) {
            try require(
                progress.defeatedEnemies.isSuperset(of: [
                    .recordsAdministrator,
                    .observationResidual
                ]),
                "8층 선행 전투 완료"
            )
        }
    }

    private func require(_ condition: @autoclosure () -> Bool, _ name: String) throws {
        guard condition() else {
            throw GameProgressValidationError.missingRequirement(name)
        }
    }

    private func floor(for scene: SceneID) -> FloorID {
        switch scene {
        case .floor10MeetingRoom,
             .floor10Office,
             .floor10GlyphArchive,
             .floor10TrainingWall,
             .floor10DescentDoor:
            .floor10
        case .floor9Entrance,
             .floor9RecordsPreparation,
             .floor9RecordsEncounter,
             .floor9RecordsBattle,
             .floor9RecordsDefeated,
             .floor9RewardVault,
             .floor9DescentDoor:
            .floor9
        case .floor8Antechamber,
             .floor8ProtectionRoom,
             .floor8ResidualPreparation,
             .floor8ResidualEncounter,
             .floor8ResidualBattle,
             .floor8ResidualDefeated,
             .floor8SealedDoor,
             .floor8AdministratorPreparation,
             .floor8AdministratorEncounter,
             .floor8AdministratorBattle,
             .floor8AdministratorDefeated,
             .floor8Reward,
             .floor8DescentDoor:
            .floor8
        case .demoComplete:
            .floor7
        }
    }

    private func checkpoints(for scene: SceneID) -> Set<CheckpointID> {
        switch scene {
        case .floor10MeetingRoom,
             .floor10Office,
             .floor10GlyphArchive,
             .floor10TrainingWall,
             .floor10DescentDoor:
            [.floor10Start]
        case .floor9Entrance:
            [.floor10Complete]
        case .floor9RecordsPreparation, .floor9RecordsEncounter, .floor9RecordsBattle:
            [.recordsBattle]
        case .floor9RecordsDefeated, .floor9RewardVault, .floor9DescentDoor:
            [.recordsDefeated]
        case .floor8Antechamber, .floor8ProtectionRoom:
            [.floor8Start]
        case .floor8ResidualPreparation, .floor8ResidualEncounter, .floor8ResidualBattle:
            [.residualBattle]
        case .floor8ResidualDefeated, .floor8SealedDoor:
            [.residualDefeated]
        case .floor8AdministratorPreparation, .floor8AdministratorEncounter, .floor8AdministratorBattle:
            [.observationBattle]
        case .floor8AdministratorDefeated, .floor8Reward, .floor8DescentDoor:
            [.observationDefeated]
        case .demoComplete:
            Set(CheckpointID.allCases.filter { $0.expansionDestination != nil })
        }
    }

}
