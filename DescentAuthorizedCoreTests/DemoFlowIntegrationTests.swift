import XCTest
@testable import DescentAuthorizedCore

final class DemoFlowIntegrationTests: XCTestCase {
    func testRecordsPreparationWaitsForExplicitStartAndSurvivesRestore() throws {
        var seed = GameProgress.newGame
        seed.furthestCheckpoint = .recordsBattle
        var controller = GameProgressionController(progress: seed)
        _ = try controller.travel(to: .recordsBattle)
        var session = DemoGameSession(progress: controller.progress)
        XCTAssertEqual(session.progress.currentScene, .floor9RecordsPreparation)
        XCTAssertThrowsError(try session.handle(.beginRecordsBattle))
        XCTAssertNil(session.encounter)
        XCTAssertNoThrow(try GameProgressValidator().validate(session.progress))

        let store = InMemoryGameSaveStore()
        try session.save(to: store)
        session = try DemoGameSession.restore(from: store)
        XCTAssertEqual(session.progress.currentScene, .floor9RecordsPreparation)
        _ = try session.handle(.configureLoadout([.riftSeverance], protectedAttack: nil, protectedDefense: nil))
        XCTAssertEqual(session.progress.currentScene, .floor9RecordsPreparation)
        _ = try session.handle(.enterRecordsEncounter)
        XCTAssertEqual(session.progress.currentScene, .floor9RecordsEncounter)
        XCTAssertThrowsError(try session.handle(.enterRecordsEncounter))
        XCTAssertNil(session.encounter)
        _ = try session.handle(.beginRecordsBattle)
        XCTAssertEqual(session.progress.currentScene, .floor9RecordsBattle)
    }

    func testLegacyEncounterSaveReturnsToPreparationWithoutLosingHP() throws {
        for (checkpoint, encounter, preparation) in [
            (CheckpointID.recordsBattle, SceneID.floor9RecordsEncounter, SceneID.floor9RecordsPreparation),
            (.residualBattle, .floor8ResidualEncounter, .floor8ResidualPreparation),
            (.observationBattle, .floor8AdministratorEncounter, .floor8AdministratorPreparation)
        ] {
            var seed = GameProgress.newGame
            seed.furthestCheckpoint = .observationBattle
            var controller = GameProgressionController(progress: seed)
            _ = try controller.travel(to: checkpoint)
            var progress = controller.progress
            progress.currentScene = encounter
            progress.playerHP = 73
            let session = DemoGameSession(progress: progress)
            XCTAssertEqual(session.progress.currentScene, preparation)
            XCTAssertEqual(session.progress.playerHP, 73)
            XCTAssertNoThrow(try GameProgressValidator().validate(session.progress))
        }
    }

    func testReferencePlaythroughReachesDemoEndingThroughAllBattles() throws {
        var session = DemoGameSession()

        _ = try session.handle(.leaveMeetingRoom)
        _ = try session.handle(.learnSpell(.afterglowErasure))
        _ = try session.handle(.completeTraining(
            spell: .afterglowErasure,
            grade: .perfect
        ))
        _ = try session.handle(.learnSpell(.riftSeverance))
        _ = try session.handle(.completeTraining(
            spell: .riftSeverance,
            grade: .perfect
        ))
        _ = try session.handle(.approveDescentDoor)

        _ = try session.handle(.enterRecordsBattle)
        _ = try session.handle(.enterRecordsEncounter)
        _ = try session.handle(.beginRecordsBattle)
        try winCurrentEncounter(in: &session)
        _ = try session.handle(.continueAfterRecordsDefeat)
        _ = try session.handle(.selectReward("floor9-barrier"))
        _ = try session.handle(.completeRewardLearning(
            candidateID: "floor9-barrier",
            grade: .perfect
        ))
        _ = try session.handle(.approveDescentDoor)

        _ = try session.handle(.enterProtectionRoom)
        _ = try session.handle(.learnSpell(.basicBarrier))
        _ = try session.handle(.completeProtectionTraining(grade: .perfect))
        _ = try session.handle(.enterResidualEncounter)
        _ = try session.handle(.beginResidualBattle)
        try winCurrentEncounter(in: &session)

        _ = try session.handle(.continueAfterResidualDefeat)
        _ = try session.handle(.completeScrollLearning(
            spell: .sealRelease,
            grade: .perfect
        ))

        _ = try session.handle(.releaseObservationDoor)
        XCTAssertEqual(session.progress.currentScene, .floor8AdministratorPreparation)
        _ = try session.handle(.enterAdministratorEncounter)
        _ = try session.handle(.beginAdministratorBattle)
        try winCurrentEncounter(in: &session)
        _ = try session.handle(.continueAfterAdministratorDefeat)
        _ = try session.handle(.selectReward("floor8-rupture"))
        _ = try session.handle(.completeRewardLearning(
            candidateID: "floor8-rupture",
            grade: .perfect
        ))
        let endingEvents = try session.handle(.approveDescentDoor)

        XCTAssertEqual(session.progress.currentFloor, .floor7)
        XCTAssertEqual(session.progress.currentScene, .demoComplete)
        XCTAssertEqual(session.progress.defeatedEnemies, Set([EnemyID.recordsAdministrator, .observationResidual, .observationAdministrator]))
        XCTAssertEqual(session.progress.learnedSpells, Set([SpellID.afterglowErasure, .riftSeverance, .barrierPiercing, .basicBarrier, .sealRelease, .focusedRupture]))
        XCTAssertTrue(session.progress.isDemoComplete)
        XCTAssertTrue(endingEvents.contains(.progression(.demoCompleted)))
        XCTAssertNoThrow(try GameProgressValidator().validate(session.progress))
        XCTAssertEqual(session.progress.expansion?.floorNumber, 7)
        XCTAssertEqual(session.progress.expansion?.stage, .entrance)
        _ = try session.handle(.advanceExpansion)
        XCTAssertEqual(session.progress.expansion?.stage, .preparation)
        _ = try session.handle(.advanceExpansion)
        XCTAssertEqual(session.progress.expansion?.stage, .residualEncounter)
        _ = try session.handle(.advanceExpansion)
        XCTAssertEqual(session.progress.expansion?.stage, .residualBattle)
        _ = try session.handle(.startEncounter)
        XCTAssertNotNil(session.battleState)
        XCTAssertEqual(session.battleState?.enemy.id,
            .enemy(try XCTUnwrap(ExpansionEnemyCatalog.enemy(floor: 7, isBoss: false)).id))
    }

    private func winCurrentEncounter(
        in session: inout DemoGameSession,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        _ = try session.handle(.startEncounter)
        var turnSafetyCounter = 0

        while session.encounter != nil {
            turnSafetyCounter += 1
            XCTAssertLessThan(turnSafetyCounter, 24, file: file, line: line)
            guard let battle = session.battleState else {
                XCTFail("전투 상태가 사라졌습니다.", file: file, line: line)
                return
            }
            if battle.phase == .defeat {
                XCTFail("기준 문양 플레이가 패배했습니다.", file: file, line: line)
                return
            }

            let turnBeforeCasting = battle.turnNumber
            if battle.phase == .playerTurn {
                try castTurn(in: &session)
            }
            if session.encounter != nil,
               session.battleState?.phase == .playerTurn,
               session.battleState?.turnNumber == turnBeforeCasting {
                _ = try session.handle(.finishTurn)
            }
        }
    }

    private func castTurn(in session: inout DemoGameSession) throws {
        guard let initialState = session.battleState else { return }

        if initialState.enemy.absoluteBarrierCharges > 0 {
            if initialState.enemy.id == .enemy(.observationAdministrator),
               session.progress.spellMastery[.sealRelease] == nil {
                try cast(.afterglowErasure, in: &session)
            }
            if canCast(.sealRelease, in: session) {
                try cast(.sealRelease, in: &session)
            }
        }

        guard let state = session.battleState,
              state.phase == .playerTurn,
              state.resources.remainingStrokes > 0 else {
            return
        }

        if isStrongAttack(state.currentEnemyIntent), canCast(.basicBarrier, in: session) {
            try cast(.basicBarrier, in: &session)
        } else if canCast(.riftSeverance, in: session) {
            try cast(.riftSeverance, in: &session)
        } else if canCast(.afterglowErasure, in: session) {
            try cast(.afterglowErasure, in: &session)
        }

        if let updatedState = session.battleState,
           !isStrongAttack(updatedState.currentEnemyIntent),
           canCast(.afterglowErasure, in: session) {
            try cast(.afterglowErasure, in: &session)
        }
    }

    private func canCast(_ spellID: SpellID, in session: DemoGameSession) -> Bool {
        guard let state = session.battleState,
              state.phase == .playerTurn,
              state.learnedSpells.contains(spellID) else {
            return false
        }
        let spell = SpellCatalog.spell(spellID)
        return state.resources.remainingStrokes >= spell.requiredStrokes
            && state.resources.remainingMana >= spell.recommendedMana
    }

    private func cast(_ spellID: SpellID, in session: inout DemoGameSession) throws {
        let spell = SpellCatalog.spell(spellID)
        _ = try session.handle(.castSpell(
            spell: spellID,
            strokes: spell.glyph.strokes.map { DrawnStroke(points: $0.referencePath) },
            inputMethod: .pencil
        ))
    }

    private func isStrongAttack(_ action: EnemyAction?) -> Bool {
        guard case let .attack(_, _, isStrong) = action else { return false }
        return isStrong
    }
}
