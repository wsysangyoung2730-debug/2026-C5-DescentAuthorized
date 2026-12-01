import Foundation

// MARK: - Glyph domain

struct NormalizedPoint: Codable, Hashable, Sendable {
    let x: Double
    let y: Double

    init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    func distance(to other: NormalizedPoint) -> Double {
        hypot(other.x - x, other.y - y)
    }
}

struct NormalizedRect: Codable, Hashable, Sendable {
    let minX: Double
    let minY: Double
    let maxX: Double
    let maxY: Double

    init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        precondition(minX <= maxX && minY <= maxY)
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    func contains(_ point: NormalizedPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }
}

enum DrawingInputMethod: String, Codable, Sendable {
    case pencil
    case finger
}

struct DrawnStroke: Codable, Equatable, Sendable {
    let points: [NormalizedPoint]
    let duration: TimeInterval?

    init(points: [NormalizedPoint], duration: TimeInterval? = nil) {
        self.points = points
        self.duration = duration
    }
}

struct ErasureZone: Codable, Hashable, Sendable {
    let id: String
    let bounds: NormalizedRect
    let manaMultiplier: Double

    init(id: String, bounds: NormalizedRect, manaMultiplier: Double = 1.75) {
        self.id = id
        self.bounds = bounds
        self.manaMultiplier = manaMultiplier
    }
}

enum GlyphDifficulty: String, Codable, Sendable {
    case easy
    case normal
    case hard
}

struct GlyphStrokeSpec: Codable, Equatable, Sendable {
    let start: NormalizedPoint
    let end: NormalizedPoint
    let requiredNodes: [NormalizedPoint]
    let optionalNodes: [NormalizedPoint]
    let referencePath: [NormalizedPoint]
    let nodeRadius: Double
    let pathRadius: Double
    let optionalNodeGradeCap: CastingGrade?

    init(
        start: NormalizedPoint,
        end: NormalizedPoint,
        requiredNodes: [NormalizedPoint],
        optionalNodes: [NormalizedPoint] = [],
        referencePath: [NormalizedPoint],
        nodeRadius: Double,
        pathRadius: Double,
        optionalNodeGradeCap: CastingGrade? = nil
    ) {
        precondition(referencePath.count >= 2)
        self.start = start
        self.end = end
        self.requiredNodes = requiredNodes
        self.optionalNodes = optionalNodes
        self.referencePath = referencePath
        self.nodeRadius = nodeRadius
        self.pathRadius = pathRadius
        self.optionalNodeGradeCap = optionalNodeGradeCap
    }
}

struct GlyphCrossingRequirement: Codable, Equatable, Sendable {
    let firstStrokeIndex: Int
    let secondStrokeIndex: Int
    let center: NormalizedPoint
    let radius: Double
}

struct GlyphDefinition: Codable, Equatable, Sendable {
    let difficulty: GlyphDifficulty
    let strokes: [GlyphStrokeSpec]
    let crossings: [GlyphCrossingRequirement]

    var requiredStrokeCount: Int { strokes.count }
}

enum CastingGrade: String, Codable, CaseIterable, Comparable, Sendable {
    case rejected
    case incomplete
    case approved
    case precise
    case perfect

    static func < (lhs: CastingGrade, rhs: CastingGrade) -> Bool {
        let order = Self.allCases
        return order.firstIndex(of: lhs)! < order.firstIndex(of: rhs)!
    }
}

enum CastingFailure: String, Codable, Equatable, Sendable {
    case noInput
    case wrongStrokeCount
    case invalidStart
    case missingRequiredNode
    case invalidEnd
    case missingCrossing
    case manaDepleted
    case incompleteGlyph
}

struct CastingScoreBreakdown: Codable, Equatable, Sendable {
    let nodes: Double
    let path: Double
    let structure: Double
    let manaEfficiency: Double
    let speed: Double
}

struct CastingEvaluation: Codable, Equatable, Sendable {
    let score: Double
    let grade: CastingGrade
    let failure: CastingFailure?
    let manaUsed: Double
    let manaUsedInErasureZones: Double
    let passedRequiredNodeCount: Int
    let requiredNodeCount: Int
    let breakdown: CastingScoreBreakdown
    let effectStrength: Double

    var succeeded: Bool { grade != .rejected }
}

// MARK: - Spell domain

enum SpellID: String, Codable, CaseIterable, Sendable {
    case afterglowErasure
    case riftSeverance
    case barrierPiercing
    case basicBarrier
    case sealRelease
    case chainInscription
    case condensedBarrier
    case purificationGlyph
    case lingeringBarrier
    case focusedRupture
    case axisSeverance
    case anchorGuard
    case consequenceErasure
    case outputReduction
    case executionDelay
    case advanceVerdict
    case causalCushion
    case memorySeverance
    case memorySuture
    case mimicProhibition
    case bloodSealPiercing
    case limitBarrier
    case executionNullification
    case directHitProhibition
    case responsibilitySeverance
    case isolationBarrier
    case pressureRelease
    case handoffBarrier
}

enum SpellCategory: String, Codable, Sendable {
    case attack
    case defense
    case dispel
    case debuff
}

enum ScrollTier: String, Codable, Sendable {
    case worn
    case engraved
    case sealed
    case forbidden
}

enum SpellEffect: Codable, Equatable, Sendable {
    case damage(minimum: Int, maximum: Int, piercesNormalBarrier: Bool)
    case fixedBarrier(minimum: Int, maximum: Int, maxStack: Int)
    case dispelAbsoluteBarrier(minimumCharges: Int, maximumCharges: Int)
    case expansion(ExpansionSpellEffect)

    var range: ClosedRange<Int> {
        switch self {
        case let .damage(minimum, maximum, _),
             let .fixedBarrier(minimum, maximum, _):
            minimum...maximum
        case let .dispelAbsoluteBarrier(minimumCharges, maximumCharges):
            minimumCharges...maximumCharges
        case let .expansion(effect):
            effect.range
        }
    }
}

struct SpellDefinition: Codable, Equatable, Sendable {
    let id: SpellID
    let name: String
    let category: SpellCategory
    let tier: ScrollTier
    let recommendedMana: Double
    let effect: SpellEffect
    let glyph: GlyphDefinition

    var requiredStrokes: Int { glyph.requiredStrokeCount }
}

enum DescentDoorGlyphID: String, Codable, CaseIterable, Sendable {
    case floor10
    case floor9
    case floor8
    case floor4Approval1, floor4Approval2, floor4Approval3
    case floor3Approval1, floor3Approval2, floor3Approval3
    case floor2Approval1, floor2Approval2, floor2Approval3
    case floor1Approval1, floor1Approval2, floor1Approval3
}

struct DescentDoorGlyphDefinition: Codable, Equatable, Sendable {
    let id: DescentDoorGlyphID
    let name: String
    let recommendedMana: Double
    let glyph: GlyphDefinition

    var requiredStrokes: Int { glyph.requiredStrokeCount }
}

// MARK: - Combat domain

enum CombatantID: Codable, Hashable, Sendable {
    case player
    case enemy(EnemyID)
}

struct CombatantState: Codable, Equatable, Sendable {
    let id: CombatantID
    let name: String
    let maxHP: Int
    var hp: Int
    var normalBarrier: Int
    var absoluteBarrierCharges: Int

    init(
        id: CombatantID,
        name: String,
        maxHP: Int,
        hp: Int? = nil,
        normalBarrier: Int = 0,
        absoluteBarrierCharges: Int = 0
    ) {
        precondition(maxHP > 0)
        self.id = id
        self.name = name
        self.maxHP = maxHP
        self.hp = min(max(hp ?? maxHP, 0), maxHP)
        self.normalBarrier = max(normalBarrier, 0)
        self.absoluteBarrierCharges = max(absoluteBarrierCharges, 0)
    }

    var isDefeated: Bool { hp <= 0 }
    var hpFraction: Double { Double(hp) / Double(maxHP) }
}

struct TurnResources: Codable, Equatable, Sendable {
    let maximumMana: Double
    let maximumStrokes: Int
    var remainingMana: Double
    var remainingStrokes: Int

    static let demoDefault = TurnResources(
        maximumMana: 100,
        maximumStrokes: 2,
        remainingMana: 100,
        remainingStrokes: 2
    )

    mutating func reset() {
        remainingMana = maximumMana
        remainingStrokes = maximumStrokes
    }
}

enum BattlePhase: String, Codable, Sendable {
    case preparing
    case playerTurn
    case resolvingPlayerSpell
    case resolvingEnemyAction
    case victory
    case defeat
}

enum EnemyID: String, Codable, CaseIterable, Sendable {
    case recordsAdministrator
    case observationResidual
    case observationAdministrator
    case coordinateDriftResidual
    case coordinateCorrectionAdministrator
    case delayedConsequenceResidual
    case causalityVerificationAdministrator
    case memoryOmissionResidual
    case memoryOriginalAdministrator
    case signatureMimicResidual
    case rejectionExecutionResidual
    case responsibilityAuditAdministrator
    case consentCustodianResidual
    case quarantineEnforcerResidual
    case voluntaryQuarantineAdministrator
    case overloadResidual
    case backflowBlockerResidual
    case sealMaintenanceAdministrator
    case identityComparisonResidual
    case exitReviewResidual
    case finalAuthorizationAdministrator
}

enum EnemyAction: Codable, Equatable, Sendable {
    case attack(name: String, damage: Int, isStrong: Bool)
    case grantNormalBarrier(name: String, amount: Int)
    case grantAbsoluteBarrier(name: String, charges: Int)
    case telegraph(name: String, upcomingActionName: String)
    case expansion(name: String, action: ExpansionEnemyAction)

    var name: String {
        switch self {
        case let .attack(name, _, _),
             let .grantNormalBarrier(name, _),
             let .grantAbsoluteBarrier(name, _),
             let .telegraph(name, _),
             let .expansion(name, _):
            name
        }
    }
}

enum EnemyThresholdEffect: Codable, Equatable, Sendable {
    case addErasureZone(ErasureZone)
    case grantAbsoluteBarrier(charges: Int)
}

struct EnemyThresholdRule: Codable, Equatable, Sendable {
    let id: String
    let hpFraction: Double
    let effect: EnemyThresholdEffect
}

struct EnemyDefinition: Codable, Equatable, Sendable {
    let id: EnemyID
    let name: String
    let maxHP: Int
    let startingAbsoluteBarrierCharges: Int
    let pattern: [EnemyAction]
    let thresholdRules: [EnemyThresholdRule]
}

enum BattleEvent: Equatable, Sendable {
    case battleStarted(enemy: EnemyID)
    case turnStarted(number: Int, intent: EnemyAction)
    case spellResolved(spell: SpellID, grade: CastingGrade)
    case spellRejected(spell: SpellID, reason: CastingFailure)
    case resourcesChanged(mana: Double, strokes: Int)
    case damageApplied(target: CombatantID, amount: Int, remainingHP: Int)
    case normalBarrierChanged(target: CombatantID, amount: Int)
    case absoluteBarrierChanged(target: CombatantID, charges: Int)
    case attackNegatedByAbsoluteBarrier(target: CombatantID)
    case erasureZoneAdded(ErasureZone)
    case enemyActionStarted(EnemyAction)
    case enemyActionCancelled
    /// Execution is distinct from registration, cancellation, and delayed reservations.
    case scheduledDamageExecuted(name: String, damage: Int)
    case expansionChanged(message: String)
    case healingApplied(amount: Int, remainingHP: Int)
    case victory(EnemyID)
    case defeat
}

// MARK: - Progression domain

enum FloorID: Int, Codable, CaseIterable, Sendable {
    case floor10 = 10
    case floor9 = 9
    case floor8 = 8
    case floor7 = 7
}

enum SceneID: String, Codable, Sendable {
    case floor10MeetingRoom
    case floor10Office
    case floor10GlyphArchive
    case floor10TrainingWall
    case floor10DescentDoor
    case floor9Entrance
    case floor9RecordsPreparation
    case floor9RecordsEncounter
    case floor9RecordsBattle
    case floor9RecordsDefeated
    case floor9RewardVault
    case floor9DescentDoor
    case floor8Antechamber
    case floor8ProtectionRoom
    case floor8ResidualPreparation
    case floor8ResidualEncounter
    case floor8ResidualBattle
    case floor8ResidualDefeated
    case floor8SealedDoor
    case floor8AdministratorPreparation
    case floor8AdministratorEncounter
    case floor8AdministratorBattle
    case floor8AdministratorDefeated
    case floor8Reward
    case floor8DescentDoor
    case demoComplete
}

enum CheckpointID: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case floor10Start
    case floor10Complete
    case recordsBattle
    case recordsDefeated
    case floor8Start
    case residualBattle
    case residualDefeated
    case observationBattle
    case observationDefeated
    case demoComplete
    case floor7Encounter, floor7SealedDoor, floor7BossEncounter, floor7Reward, floor7Descent
    case floor6Investigation, floor6Learning, floor6Encounter, floor6SealedDoor
    case floor6BossEncounter, floor6Reward, floor6Descent
    case floor5Investigation, floor5Encounter, floor5SealedDoor, floor5BossEncounter
    case floor5Reward, floor5Descent, floor5Complete
    case floor4Encounter, floor4ResidualGate, floor4SecondEncounter, floor4RecordReward, floor4SealedDoor, floor4BossEncounter, floor4Reward, floor4Descent
    case floor3Investigation, floor3Encounter, floor3ResidualGate, floor3SecondEncounter, floor3RecordReward, floor3SealedDoor, floor3BossEncounter, floor3Reward, floor3Descent
    case floor2Investigation, floor2Encounter, floor2ResidualGate, floor2SecondEncounter, floor2SealedDoor, floor2BossEncounter, floor2Reward, floor2Descent
    case floor1Investigation, floor1Encounter, floor1ResidualGate, floor1SecondEncounter, floor1SealedDoor, floor1BossEncounter, floor1FinalRecord, floor1Descent
    case towerHandoffComplete

    var progressionIndex: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }
}

enum TutorialFlag: String, Codable, Hashable, Sendable {
    case cardSelection
    case drawing
    case mana
    case strokeCount
    case enemyIntent
    case hp
    case normalBarrier
    case erasureZone
    case rewardSelection
    case defense
    case strongAttack
    case absoluteBarrier
    case dispel
}

struct RewardCandidate: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let obscuredName: String
    let category: SpellCategory
    let tier: ScrollTier
    let resolvedSpell: SpellID?
}

struct SpellMastery: Codable, Equatable, Sendable {
    var bestGrade: CastingGrade
    var successfulCasts: Int
}

struct GameProgress: Codable, Equatable, Sendable {
    static let currentSaveVersion = 8

    var saveVersion: Int
    var currentFloor: FloorID
    var currentScene: SceneID
    var checkpoint: CheckpointID
    var furthestCheckpoint: CheckpointID
    var playerHP: Int
    var learnedSpells: Set<SpellID> {
        didSet {
            synchronizeLoadout()
            let additions = learnedSpells.subtracting(oldValue)
            for id in SpellID.allCases where additions.contains(id) && !equippedSpells.contains(id) {
                if LoadoutRules.canAutomaticallyEquip(id, alongside: equippedSpells) { equippedSpells.append(id) }
            }
            synchronizeLoadout()
        }
    }
    /// Ordered battle cards, separate from the complete learned collection.
    var equippedSpells: [SpellID]
    var protectedAttack: SpellID?
    var protectedDefense: SpellID?
    var loadoutTutorials: Set<LoadoutTutorialFlag>
    /// Later floors retain the existing 10–8F checkpoint as their migration anchor.
    var expansion: ExpansionProgress?
    var defeatedEnemies: Set<EnemyID>
    var readRecordIDs: Set<String>
    var tutorials: Set<TutorialFlag>
    var tutorialProgress: TutorialProgress
    var spellMastery: [SpellID: SpellMastery]
    var completedTrainingSpells: Set<SpellID>
    var selectedRewardIDs: [String]
    /// Latest choice per floor, independent of the inventory at a rewound checkpoint.
    var checkpointRewardChoices: [Int: String] = [:]
    var lowerRewardOffers: [String: [RewardCandidate]] = [:]
    var lowerRewardChoices: [String: String] = [:]
    var completedLowerRewardSites: Set<String> = []
    var isDemoComplete: Bool
    var actOne = ActOneProgress()

    init(
        saveVersion: Int,
        currentFloor: FloorID,
        currentScene: SceneID,
        checkpoint: CheckpointID,
        furthestCheckpoint: CheckpointID? = nil,
        playerHP: Int,
        learnedSpells: Set<SpellID>,
        defeatedEnemies: Set<EnemyID>,
        readRecordIDs: Set<String>,
        tutorials: Set<TutorialFlag>,
        tutorialProgress: TutorialProgress = .empty,
        spellMastery: [SpellID: SpellMastery],
        completedTrainingSpells: Set<SpellID>,
        selectedRewardIDs: [String],
        isDemoComplete: Bool,
        equippedSpells: [SpellID]? = nil,
        protectedAttack: SpellID? = nil,
        protectedDefense: SpellID? = nil,
        loadoutTutorials: Set<LoadoutTutorialFlag> = [],
        expansion: ExpansionProgress? = nil
    ) {
        self.saveVersion = saveVersion
        self.currentFloor = currentFloor
        self.currentScene = currentScene
        self.checkpoint = checkpoint
        self.furthestCheckpoint = furthestCheckpoint ?? checkpoint
        self.playerHP = playerHP
        self.learnedSpells = learnedSpells
        self.equippedSpells = LoadoutRules.normalized(
            equippedSpells ?? LoadoutRules.defaultSpells(from: learnedSpells),
            learned: learnedSpells
        )
        self.protectedAttack = LoadoutRules.protectedSpell(
            preferred: protectedAttack, category: .attack, equipped: self.equippedSpells
        )
        self.protectedDefense = LoadoutRules.protectedSpell(
            preferred: protectedDefense, category: .defense, equipped: self.equippedSpells
        )
        self.loadoutTutorials = loadoutTutorials
        self.expansion = expansion
        self.defeatedEnemies = defeatedEnemies
        self.readRecordIDs = readRecordIDs
        self.tutorials = tutorials
        self.tutorialProgress = tutorialProgress
        self.spellMastery = spellMastery
        self.completedTrainingSpells = completedTrainingSpells
        self.selectedRewardIDs = selectedRewardIDs
        self.isDemoComplete = isDemoComplete
    }

    static let newGame = GameProgress(
        saveVersion: currentSaveVersion,
        currentFloor: .floor10,
        currentScene: .floor10MeetingRoom,
        checkpoint: .floor10Start,
        playerHP: 100,
        learnedSpells: [],
        defeatedEnemies: [],
        readRecordIDs: [],
        tutorials: [],
        tutorialProgress: .empty,
        spellMastery: [:],
        completedTrainingSpells: [],
        selectedRewardIDs: [],
        isDemoComplete: false
    )

    private enum CodingKeys: String, CodingKey {
        case saveVersion
        case currentFloor
        case currentScene
        case checkpoint
        case furthestCheckpoint
        case playerHP
        case learnedSpells
        case equippedSpells
        case protectedAttack
        case protectedDefense
        case loadoutTutorials
        case expansion
        case defeatedEnemies
        case readRecordIDs
        case tutorials
        case tutorialProgress
        case spellMastery
        case completedTrainingSpells
        case selectedRewardIDs
        case checkpointRewardChoices
        case lowerRewardOffers, lowerRewardChoices, completedLowerRewardSites
        case isDemoComplete
        case actOne
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decodeIfPresent(Int.self, forKey: .saveVersion) ?? 1
        guard (1...Self.currentSaveVersion).contains(decodedVersion) else {
            throw GameProgressValidationError.unsupportedVersion(decodedVersion)
        }
        currentFloor = try container.decode(FloorID.self, forKey: .currentFloor)
        currentScene = try container.decode(SceneID.self, forKey: .currentScene)
        checkpoint = try container.decode(CheckpointID.self, forKey: .checkpoint)
        furthestCheckpoint = try container.decodeIfPresent(
            CheckpointID.self,
            forKey: .furthestCheckpoint
        ) ?? checkpoint
        playerHP = try container.decode(Int.self, forKey: .playerHP)
        learnedSpells = try container.decodeIfPresent(Set<SpellID>.self, forKey: .learnedSpells) ?? []
        let decodedEquipped = try container.decodeIfPresent([SpellID].self, forKey: .equippedSpells)
        equippedSpells = LoadoutRules.normalized(
            decodedEquipped ?? LoadoutRules.defaultSpells(from: learnedSpells),
            learned: learnedSpells
        )
        protectedAttack = LoadoutRules.protectedSpell(
            preferred: try container.decodeIfPresent(SpellID.self, forKey: .protectedAttack),
            category: .attack,
            equipped: equippedSpells
        )
        protectedDefense = LoadoutRules.protectedSpell(
            preferred: try container.decodeIfPresent(SpellID.self, forKey: .protectedDefense),
            category: .defense,
            equipped: equippedSpells
        )
        loadoutTutorials = try container.decodeIfPresent(
            Set<LoadoutTutorialFlag>.self, forKey: .loadoutTutorials
        ) ?? []
        expansion = try container.decodeIfPresent(ExpansionProgress.self, forKey: .expansion)
        defeatedEnemies = try container.decodeIfPresent(Set<EnemyID>.self, forKey: .defeatedEnemies) ?? []
        readRecordIDs = try container.decodeIfPresent(Set<String>.self, forKey: .readRecordIDs) ?? []
        tutorials = try container.decodeIfPresent(Set<TutorialFlag>.self, forKey: .tutorials) ?? []
        spellMastery = try container.decodeIfPresent(
            [SpellID: SpellMastery].self,
            forKey: .spellMastery
        ) ?? [:]
        completedTrainingSpells = try container.decodeIfPresent(
            Set<SpellID>.self,
            forKey: .completedTrainingSpells
        ) ?? []
        selectedRewardIDs = try container.decodeIfPresent([String].self, forKey: .selectedRewardIDs) ?? []
        isDemoComplete = try container.decodeIfPresent(Bool.self, forKey: .isDemoComplete) ?? false
        actOne = try container.decodeIfPresent(ActOneProgress.self, forKey: .actOne) ?? ActOneProgress()

        if let decodedProgress = try container.decodeIfPresent(
            TutorialProgress.self,
            forKey: .tutorialProgress
        ) {
            tutorialProgress = decodedProgress
        } else {
            tutorialProgress = .migratedLegacy(
                floor: currentFloor,
                scene: currentScene,
                checkpoint: checkpoint,
                learnedSpells: learnedSpells,
                legacyFlags: tutorials
            )
        }
        saveVersion = max(decodedVersion, Self.currentSaveVersion)
        migrateLegacyRewards(fromVersion: decodedVersion)
        checkpointRewardChoices = try container.decodeIfPresent([Int: String].self, forKey: .checkpointRewardChoices) ?? [:]
        lowerRewardOffers = try container.decodeIfPresent([String: [RewardCandidate]].self, forKey: .lowerRewardOffers) ?? [:]
        lowerRewardChoices = try container.decodeIfPresent([String: String].self, forKey: .lowerRewardChoices) ?? [:]
        completedLowerRewardSites = try container.decodeIfPresent(Set<String>.self, forKey: .completedLowerRewardSites) ?? []
        rememberCheckpointRewards()
        migrateExpansionCheckpoint()

    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentSaveVersion, forKey: .saveVersion)
        try container.encode(currentFloor, forKey: .currentFloor)
        try container.encode(currentScene, forKey: .currentScene)
        try container.encode(checkpoint, forKey: .checkpoint)
        try container.encode(furthestCheckpoint, forKey: .furthestCheckpoint)
        try container.encode(playerHP, forKey: .playerHP)
        try container.encode(learnedSpells, forKey: .learnedSpells)
        try container.encode(equippedSpells, forKey: .equippedSpells)
        try container.encodeIfPresent(protectedAttack, forKey: .protectedAttack)
        try container.encodeIfPresent(protectedDefense, forKey: .protectedDefense)
        try container.encode(loadoutTutorials, forKey: .loadoutTutorials)
        try container.encodeIfPresent(expansion, forKey: .expansion)
        try container.encode(defeatedEnemies, forKey: .defeatedEnemies)
        try container.encode(readRecordIDs, forKey: .readRecordIDs)
        try container.encode(tutorials, forKey: .tutorials)
        try container.encode(tutorialProgress, forKey: .tutorialProgress)
        try container.encode(spellMastery, forKey: .spellMastery)
        try container.encode(completedTrainingSpells, forKey: .completedTrainingSpells)
        try container.encode(selectedRewardIDs, forKey: .selectedRewardIDs)
        try container.encode(checkpointRewardChoices, forKey: .checkpointRewardChoices)
        try container.encode(lowerRewardOffers, forKey: .lowerRewardOffers)
        try container.encode(lowerRewardChoices, forKey: .lowerRewardChoices)
        try container.encode(completedLowerRewardSites, forKey: .completedLowerRewardSites)
        try container.encode(isDemoComplete, forKey: .isDemoComplete)
        if actOne != ActOneProgress() { try container.encode(actOne, forKey: .actOne) }
    }
}
