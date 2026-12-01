C5 synthetic release QA fixtures — 2026-10-23

Purpose and boundaries
- Disposable synthetic saves for targeted UI checks, not evidence of a full playthrough.
- No simulator container, existing save, production source, Git branch, remote, or UI was modified by this generator.
- Preserve the existing QA save before installing any fixture. Do not install into a real user's device.
- Repository HEAD during creation: 2987d0dca789c0c184d78b52c97a95fa4f17ad74. Concurrent UI repairs by the parent agent do not affect this fixture creation path.

Construction and validation
1. GameProgress.newGame, with only furthestCheckpoint unlocked in a synthetic seed.
2. GameProgressionController.travel(to:) reconstructs actual spells/rewards/wins/loadout.
3. Production GameProgressionController init normalizes remembered reward-choice metadata.
4. GameProgressValidator.validate, FileGameSaveStore.save/load, and GameSessionCoordinator restore.
5. Exact GameProgress equality on both file reload and session restore; valid loadout required by battle start.
6. In-memory normal commands verify the next transition without changing the saved fixture.

An initial generator assertion compared the travel result before remembered reward-choice metadata was initialized. It correctly failed exact equality. The generator now runs the production session initializer before saving and strict equality passes; validation was not relaxed. Four pre-existing RealityKit actor-isolation warnings from Generated/RealityAssetIDs.swift were emitted by the macOS harness compiler. Final build and fixture execution exited 0.

Fixture / expected normal UI path

floor01-boss-preparation.json
- Restore: displayed floor 1, currentScene demoComplete compatibility anchor, checkpoint floor1BossEncounter, expansion stage bossPreparation, residualIndex 1, HP100.
- Home -> 이어하기 -> 전투 시작 · 출전 가방 확인 -> 시작하기 -> finish boss encounter dialogue -> automatic room camera -> combat.
- Preparation coaching may appear because this synthetic seed does not mark unrelated tutorials complete. Dismiss/complete normally if shown.
- Normal commands: beginPreparedLowerBattle -> bossEncounter; advanceExpansion -> bossBattle; startEncounter -> playerTurn.

floor05-middle-gate.json
- Restore: floor5, demoComplete, checkpoint floor5SealedDoor, stage sealedDoor, HP100.
- Home -> 이어하기 -> middle seal screen immediately. Draw its displayed path in 관문 봉인 해제 문양 입력판, then 봉인 해제 시전.
- After the opening/preview sequence completes, releaseExpansionSeal(perfect) advances to bossPreparation. Entry button then reads 관리자 구역 입장하기.

floor07-descent.json
- Restore: floor7, demoComplete, checkpoint floor7Descent, stage descent, descentStage0, HP100.
- Home -> 이어하기 -> two-stage descent screen immediately, with 해제 기록 and 하강문 봉인 문양 입력판.
- Draw each displayed path as one continuous stroke. Success auto-advances stages. Reset button: 현재 단계 초기화.
- This floor has maximumAttempts nil in DescentSealProcedureConfiguration.expansion: failures are unlimited. Failure animation/retry UI must be checked separately; fixture/Core validation does not claim visual verification.
- Current source sequences: stage1 [0,3,1,4,5,8,6,9], stage2 [2,3,0,1,4,7,6,8,5]. Use the actual screen as the UI-action reference.
- Normal commands approveExpansionStage(1), (2), advanceExpansion reach floor6 entrance.

floor08-descent-entrance.json
- Restore: floor8, currentScene floor8DescentDoor, checkpoint observationDefeated, no expansion, HP100.
- Construction starts at observationDefeated and executes continueAfterAdministratorDefeat, selectReward, completeRewardLearning(perfect). It does not invent a nonexistent 8F descent checkpoint.
- Home -> 이어하기 -> 8F two-stage descent screen immediately. Each displayed path uses one continuous stroke; success auto-advances. Reset button: 전체 입력 초기화. Attempt limit is 2.
- Current source sequences: stage1 [3,0,4,6,5,8,9], stage2 [0,4,3,1,6,5,2]. Use the actual screen as the UI-action reference.
- Normal approveDescentDoor reaches floor7 entrance.

Outputs
- main.swift: generator using actual Core types and commands.
- build.sh: isolated compilation command.
- validation.log: full compiler/run log.
- results.txt: final eight passing assertions.
- manifest.txt: size and SHA256 for each synthetic save.
