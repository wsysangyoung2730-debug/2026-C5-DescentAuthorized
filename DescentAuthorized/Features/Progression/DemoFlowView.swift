import SwiftUI

struct DemoFlowView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @EnvironmentObject private var gameSession: GameSessionStore
    @EnvironmentObject private var appSettings: AppSettings
    @EnvironmentObject private var gameFeedback: GameFeedbackManager
    @EnvironmentObject private var gameCenter: GameCenterManager

    var isViewportBlocked = false
    let onExit: () -> Void
    let onSystemOverlayVisibilityChange: (Bool) -> Void

    @State private var preparedBattle: PreparedLegacyBattle?
    @State private var isShowingPauseMenu = false
    @State private var isShowingSettings = false
    @State private var retryLoadingPresentation: SceneRetryLoadingPresentation?
    @State private var checkpointPresentationID = UUID()
    @State private var checkpointTravelTask: Task<Void, Never>?
    @State private var battleTutorialStep: TutorialCoachStep?
    @State private var isNarrativeAutoAdvanceEnabled = true
    @State private var isRewardLearningInputActive = false
    @State private var pendingBossSweep: BossNarrativeSequence?
    @State private var bossSweepTask: Task<Void, Never>?
    @State private var bossSweepID: UUID?
    @StateObject private var sceneController = RealitySceneController()

    private let topHUDRailSourceSize = CGSize(width: 1774, height: 887)
    private let leftHUDPlateSourceCenter = CGPoint(x: 109, y: 433.5)
    private let rightHUDPlateSourceCenter = CGPoint(x: 1665, y: 433.5)
    private let topBarButtonHitWidth: CGFloat = 112
    private let topBarButtonHitHeight: CGFloat = 92
    private let battlePlateToStatusSpacing: CGFloat = 14
    private let battlePlayerStatusLeadingRatio: CGFloat = 0.11
    private var topBarHeight: CGFloat {
        gameSession.battleState == nil ? 96 : 112
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let floorSceneID = gameSession.presentation.floorSceneID {
                RealityStageView(
                    sceneID: floorSceneID,
                    cameraPreset: gameSession.presentation.cameraPreset,
                    erasureZones: gameSession.battleState?.activeErasureZones ?? [],
                    reducedMotion: appSettings.reducedMotion,
                    controller: sceneController,
                    onReturnToTitle: onExit
                )
                .allowsHitTesting(preparedBattle == nil && !isDialoguePresentation)
                .accessibilityHidden(preparedBattle != nil || isDialoguePresentation)
            } else {
                Color.black.ignoresSafeArea()
            }

            if let sequence = pendingBossSweep {
                bossSweepControls(floor: sequence.bossRoomSweepFloor ?? gameSession.progress.displayedFloorNumber)
            } else if isPresentationReady && preparedBattle == nil {
                if isEndingPresentation {
                    // Ending owns the native navigation bar; do not overlay the hidden battle HUD.
                    sceneView
                        .id("ending-\(checkpointPresentationID)")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if showsFloor10Opening {
                    Floor10OpeningExperienceView(
                        sceneController: sceneController,
                        isSceneReady: isPresentationReady
                    )
                    .id(checkpointPresentationID)
                    .transition(.opacity)
                } else if isNarrativePresentation {
                    ZStack(alignment: .top) {
                        sceneView
                            .id("\(gameSession.presentation.progressSceneID)-\(checkpointPresentationID)")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.top, showsRewardLearningTopBar ? topBarHeight : 0)

                        topBar
                            .frame(height: topBarHeight)
                            .clipped()
                            .opacity(showsRewardLearningTopBar ? 1 : 0)
                            .allowsHitTesting(showsRewardLearningTopBar)
                            .accessibilityHidden(!showsRewardLearningTopBar)
                            .animation(
                                .easeOut(duration: appSettings.reducedMotion ? 0 : 0.2),
                                value: showsRewardLearningTopBar
                            )
                    }
                } else {
                    VStack(spacing: 0) {
                        if !sceneController.isDescentFailurePresentationActive {
                            topBar
                                .frame(height: topBarHeight)
                                .clipped()
                                .transition(.opacity)
                        }

                        sceneView
                            .id("\(gameSession.presentation.progressSceneID)-\(checkpointPresentationID)")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .animation(
                        .easeOut(duration: appSettings.reducedMotion ? 0 : 0.24),
                        value: sceneController.isDescentFailurePresentationActive
                    )
                }
            }

            if let battle = preparedBattle {
                LoadoutPreparationView(onBegin: {
                    withAnimation(preparationTransition) {
                        guard gameSession.sendChecked(battle.preparationCompletionCommand) else { return }
                        preparedBattle = nil
                    }
                }, onCancel: {
                    withAnimation(preparationTransition) { preparedBattle = nil }
                })
                .transition(.opacity)
                .zIndex(10)
            }

            Color.black
                .opacity(sceneController.cameraFadeOpacity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.18), value: sceneController.cameraFadeOpacity)

            if let loading = retryLoadingPresentation {
                ZStack {
                    LoadingScreenView(
                        context: loading.context,
                        progress: loading.progress,
                        tip: loading.tip
                    )

                    Color.clear
                        .contentShape(Rectangle())
                }
                .ignoresSafeArea()
                .transition(.opacity)
                .zIndex(50)
            }
        }
        .tutorialCoach(
            step: isPresentationReady ? battleTutorialStep : nil,
            onNext: advanceBattleTutorial,
            onSkip: skipBattleTutorial
        )
        .ignoresSafeArea(edges: isEndingPresentation ? [] : .top)
        .environment(
            \.isGlyphInputSuspended,
            isViewportBlocked || isShowingPauseMenu || isShowingSettings || retryLoadingPresentation != nil || scenePhase != .active
        )
        .environment(\.isGameSystemOverlayPresented, isShowingPauseMenu || isShowingSettings)
        .environment(
            \.isGamePresentationSuspended,
            isViewportBlocked || isShowingPauseMenu || isShowingSettings || scenePhase != .active
        )
        .sheet(isPresented: $isShowingPauseMenu) {
            PauseMenuView(
                onTravelToCheckpoint: { checkpoint in
                    beginCheckpointTravel(to: checkpoint)
                },
                onExitToTitle: {
                    cancelBossSweep()
                    onExit()
                }
            )
        }
        .fullScreenCover(isPresented: $isShowingSettings) {
            SettingsView()
        }
        .onAppear {
            gameSession.setActOneTimerActive(isTimingGameplay)
            synchronizeBossSweepSuspension()
            queueEncounterPreparationIfNeeded()
            synchronizeLegacyDefeatVisibility()
            synchronizeRewardLearningHUD()
            reportSystemOverlayVisibility()
            synchronizeFloorMusic()
            synchronizeRecordsBattleTutorial()
            scheduleWarmup()
        }
        .onChange(of: isTimingGameplay) { _, active in
            gameSession.setActOneTimerActive(active)
        }
        .onChange(of: isViewportBlocked) { _, blocked in
            synchronizeBossSweepSuspension()
            sceneController.setPrefetchCombatBusy(gameSession.isCombatPresentationActive || blocked)
            if !blocked { scheduleWarmup() }
        }
        .onChange(of: warmupScene) { _, _ in scheduleWarmup() }
        .onChange(of: appSettings.graphicsQuality) { _, _ in scheduleWarmup() }
        .onChange(of: gameSession.isCombatPresentationActive) { _, busy in
            sceneController.setPrefetchCombatBusy(busy || isViewportBlocked)
            if !busy { scheduleWarmup() }
        }
        .onDisappear {
            gameSession.setActOneTimerActive(false)
            // A full-screen Settings cover can temporarily hide this host.
            // It suspends playback; only leaving the game cancels it.
            if !isShowingSettings && !isShowingPauseMenu {
                cancelBossSweep()
                gameSession.endGameplayPresentation()
                checkpointTravelTask?.cancel()
                checkpointTravelTask = nil
                onSystemOverlayVisibilityChange(false)
            }
            gameFeedback.stopAllAudio()
        }
        .onChange(of: isShowingPauseMenu) { _, _ in
            reportSystemOverlayVisibility()
            synchronizeBossSweepSuspension()
        }
        .onChange(of: isShowingSettings) { _, _ in
            reportSystemOverlayVisibility()
            synchronizeBossSweepSuspension()
        }
        .onChange(of: scenePhase) { _, _ in synchronizeBossSweepSuspension() }
        .onChange(of: appSettings.reducedMotion) { _, reduced in
            if reduced { sceneController.skipBossRoomSweep() }
        }
        .onChange(of: systemReduceMotion) { _, reduced in
            if reduced { sceneController.skipBossRoomSweep() }
        }
        .onChange(of: gameSession.presentation.experience) { _, experience in
            if let pendingBossSweep, experience != .narrative(pendingBossSweep) {
                cancelBossSweep()
            }
        }
        .onChange(of: gameSession.presentation.floorSceneID) { _, floorSceneID in
            if floorSceneID == nil {
                sceneController.unload()
            }
            synchronizeFloorMusic()
        }
        .onChange(of: sceneController.loadState) { _, _ in
            scheduleWarmup()
            synchronizeLegacyDefeatVisibility()
            synchronizeFloorMusic()
        }
        .onChange(of: gameSession.progress.currentFloor) { _, _ in
            synchronizeFloorMusic()
        }
        .onChange(of: gameSession.progress.currentScene) { _, _ in
            queueEncounterPreparationIfNeeded()
            synchronizeLegacyDefeatVisibility()
            synchronizeRewardLearningHUD()
            synchronizeFloorMusic()
            synchronizeRecordsBattleTutorial()
        }
        .onChange(of: gameSession.eventSequence) { _, _ in
            synchronizeRecordsBattleTutorial()
        }
        .onChange(of: retryLoadingPresentation) { _, loading in
            synchronizeBossSweepSuspension()
            if loading == nil {
                synchronizeFloorMusic()
            } else {
                gameFeedback.suspendMusicForLoading()
            }
        }
    }

    private func synchronizeLegacyDefeatVisibility() {
        guard gameSession.progress.expansion == nil else { return }
        switch gameSession.progress.currentScene {
        case .floor9RecordsDefeated, .floor9RewardVault, .floor9DescentDoor,
             .floor8ResidualDefeated, .floor8SealedDoor,
             .floor8AdministratorDefeated, .floor8Reward, .floor8DescentDoor:
            sceneController.setEnemyPreviewVisible(false)
        default: break
        }
    }

    private var warmupScene: FloorSceneID? {
        RoomWarmupDestination.next(scene: gameSession.progress.currentScene, expansion: gameSession.progress.expansion)
            .flatMap { FinalSceneContract.room(forWarmup: $0) }
    }

    private func scheduleWarmup() {
        sceneController.setPrefetchCombatBusy(gameSession.isCombatPresentationActive || isViewportBlocked)
        guard !isViewportBlocked, isPresentationReady, let next = warmupScene else { return }
        sceneController.prefetchRoom(sceneID: next, quality: appSettings.graphicsQuality)
    }

    private func reportSystemOverlayVisibility() {
        onSystemOverlayVisibilityChange(isShowingPauseMenu || isShowingSettings)
    }

    private var preparationTransition: Animation? {
        appSettings.reducedMotion || systemReduceMotion ? nil : .easeInOut(duration: 0.24)
    }

    private func showPreparation(_ battle: PreparedLegacyBattle) {
        withAnimation(preparationTransition) { preparedBattle = battle }
    }

    private func queueEncounterPreparationIfNeeded() {
        switch gameSession.progress.currentScene {
        case .floor9RecordsPreparation: showPreparation(.records)
        case .floor8ResidualPreparation: showPreparation(.residual)
        default: break
        }
    }

    private func synchronizeRewardLearningHUD() {
        let candidates: [RewardCandidate]
        if let current = gameSession.progress.expansion, current.stage == .reward {
            candidates = RewardCatalog.candidates(forFloorNumber: current.floorNumber)
        } else if case let .reward(floor) = gameSession.presentation.experience {
            candidates = RewardCatalog.candidates(for: floor)
        } else {
            isRewardLearningInputActive = false
            return
        }
        isRewardLearningInputActive = candidates.contains {
            gameSession.progress.selectedRewardIDs.contains($0.id)
        }
    }

    // Owned by the stable flow host: replacing BattleView must not cancel loading.
    private func beginEncounterRestart() {
        if gameSession.presentation.floorSceneID == nil {
            gameSession.send(.restartEncounter)
            return
        }
        guard retryLoadingPresentation == nil,
              let sceneID = gameSession.presentation.floorSceneID else { return }
        checkpointTravelTask?.cancel()
        let context = LoadingScreenContext(sceneID: sceneID)
        retryLoadingPresentation = .init(context: context, progress: 0.08,
            tip: LoadingTipCatalog.randomTip(for: context))
        checkpointTravelTask = Task { @MainActor in
            defer {
                retryLoadingPresentation = nil
                checkpointTravelTask = nil
            }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard gameSession.sendChecked(.restartEncounter) else { return }
            let destination = gameSession.presentation
            guard let room = destination.floorSceneID else { return }
            sceneController.unload()
            sceneController.load(sceneID: room, cameraPreset: destination.cameraPreset)
            while !sceneController.isReady(sceneID: room, cameraPreset: destination.cameraPreset) {
                if case .failed = sceneController.loadState { return }
                retryLoadingPresentation?.progress = max(0.15, sceneController.loadingProgress * 0.95)
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            retryLoadingPresentation?.progress = 1
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
        }
    }

    private func beginCheckpointTravel(to checkpoint: CheckpointID) {
        guard gameSession.progress.canManuallyTravel(to: checkpoint) else { return }
        cancelBossSweep()
        checkpointTravelTask?.cancel()
        let context = checkpoint.loadingContext
        let tip = LoadingTipCatalog.randomTip(for: context)

        withAnimation(.easeInOut(duration: appSettings.reducedMotion ? 0 : 0.18)) {
            retryLoadingPresentation = SceneRetryLoadingPresentation(
                context: context,
                progress: 0.08,
                tip: tip
            )
        }

        checkpointTravelTask = Task { @MainActor in
            defer {
                checkpointTravelTask = nil
                retryLoadingPresentation = nil
            }

            guard await waitForCheckpointTravel(milliseconds: 180) else { return }
            retryLoadingPresentation?.progress = 0.3

            guard gameSession.sendChecked(.travelToCheckpoint(checkpoint)) else { return }
            preparedBattle = nil
            battleTutorialStep = nil
            isRewardLearningInputActive = false
            checkpointPresentationID = UUID()
            // Even a same-room rewind must discard investigation, reward and gate animation state.
            let destination = gameSession.presentation
            sceneController.unload()
            if let room = destination.floorSceneID {
                sceneController.load(sceneID: room, cameraPreset: destination.cameraPreset)
                while !sceneController.isReady(sceneID: room, cameraPreset: destination.cameraPreset) {
                    if case .failed = sceneController.loadState { return }
                    retryLoadingPresentation?.progress = max(0.3, sceneController.loadingProgress * 0.95)
                    guard await waitForCheckpointTravel(milliseconds: 100) else { return }
                }
            }

            retryLoadingPresentation?.progress = 1
            guard await waitForCheckpointTravel(milliseconds: 180) else { return }
            withAnimation(.easeOut(duration: appSettings.reducedMotion ? 0 : 0.2)) {
                retryLoadingPresentation = nil
            }
        }
    }

    private var isCurrentSceneReady: Bool {
        guard let sceneID = gameSession.presentation.floorSceneID else { return true }
        return sceneController.isReady(
            sceneID: sceneID,
            cameraPreset: gameSession.presentation.cameraPreset
        )
    }

    private func waitForCheckpointTravel(milliseconds: Int) async -> Bool {
        let duration = appSettings.reducedMotion ? min(milliseconds, 60) : milliseconds
        do {
            try await Task.sleep(for: .milliseconds(duration))
            return !Task.isCancelled
        } catch {
            return false
        }
    }

    private func synchronizeFloorMusic() {
        let isFloorModelReady: Bool
        if let sceneID = gameSession.presentation.floorSceneID,
           case let .ready(readySceneID) = sceneController.loadState,
           readySceneID == sceneID {
            isFloorModelReady = true
        } else {
            isFloorModelReady = false
        }

        gameFeedback.synchronizeFloorMusic(
            floor: gameSession.progress.currentFloor,
            isPresentationReady: isFloorModelReady
                && retryLoadingPresentation == nil,
            keepsOutcomeMusic: keepsBattleOutcomeMusic,
            settings: appSettings.settings
        )
    }

    private func synchronizeRecordsBattleTutorial() {
        guard gameSession.progress.currentScene == .floor9RecordsBattle,
              gameSession.battleState != nil else {
            battleTutorialStep = nil
            return
        }

        let progress = gameSession.progress.tutorialProgress
        guard progress.shouldPresent(.recordsBattleBasics) else {
            battleTutorialStep = nil
            return
        }
        let step = progress.activeSequence == .recordsBattleBasics
            ? (progress.activeStep ?? .battlePlayerHP)
            : .battlePlayerHP
        if progress.activeSequence != .recordsBattleBasics {
            gameSession.send(.beginTutorial(sequence: .recordsBattleBasics, step: step))
        }
        battleTutorialStep = recordsBattleCoach(for: step)
    }

    private func recordsBattleCoach(for step: TutorialStepID) -> TutorialCoachStep? {
        switch step {
        case .battlePlayerHP:
            TutorialCoachStep(
                id: step,
                title: "전투 현황",
                message: "상단에서 전투의 전체 상태를 확인합니다. 왼쪽은 봉인관의 체력과 방벽, 가운데는 현재 턴, 오른쪽은 관리자의 체력과 방벽입니다. 방벽은 체력보다 먼저 피해를 흡수합니다.",
                targetIDs: ["battle.status"],
                placement: .bottom
            )
        case .battleTurnAndEnemyHP:
            // 이전 버전에서 이 단계에 머문 저장 데이터도 통합 안내로 안전하게 복구한다.
            TutorialCoachStep(
                id: step,
                title: "전투 현황",
                message: "상단에서 전투의 전체 상태를 확인합니다. 왼쪽은 봉인관의 체력과 방벽, 가운데는 현재 턴, 오른쪽은 관리자의 체력과 방벽입니다. 관리자 체력을 0으로 만들면 전투가 끝납니다.",
                targetIDs: ["battle.status"],
                placement: .bottom
            )
        case .battleIntent:
            TutorialCoachStep(
                id: step,
                title: "다음 행동 예고",
                message: "관리자 머리 위 심볼과 오른쪽 예고는 같은 행동을 가리킵니다. 붉은 공격은 일반 피해, 강하게 점멸하는 공격은 강공격, 푸른 방패는 일반 방벽, 금빛 방패는 절대 방벽, 보라색 예고는 다음 행동 준비입니다.",
                targetIDs: ["battle.next-action", "battle.intent-symbol"],
                placement: .bottom
            )
        case .battleResourcesAndSpells:
            TutorialCoachStep(
                id: step,
                title: "마나와 마법 선택",
                message: "마나는 선의 길이에 따라 줄고, 잔여 획은 이번 턴에 그릴 수 있는 횟수입니다. 아래 주문을 눌러 선택하고 길게 눌러 상세 정보를 확인할 수 있습니다.",
                targetIDs: ["battle.resources-and-spells"],
                placement: .top
            )
        case .battleInput:
            TutorialCoachStep(
                id: step,
                title: "문양 입력 패드",
                message: "선택한 주문의 시작점과 핵심점을 따라 문양을 그린 뒤 시전하십시오. 입력 중 예상 마나와 남은 획이 바로 반영됩니다.",
                targetIDs: ["battle.input"],
                placement: .top
            )
        case .battleLogAndEndTurn:
            TutorialCoachStep(
                id: step,
                title: "전투 기록과 턴 종료",
                message: "왼쪽 기록에서 피해와 방벽 변화를 확인합니다. 더 행동하지 않으려면 오른쪽 턴 종료를 눌러 관리자의 차례로 넘기십시오.",
                targetIDs: ["battle.log", "battle.turn-end"],
                placement: .top
            )
        default:
            nil
        }
    }

    private func advanceBattleTutorial() {
        guard let step = battleTutorialStep?.id else { return }
        let next: TutorialStepID?
        switch step {
        case .battlePlayerHP: next = .battleIntent
        case .battleTurnAndEnemyHP: next = .battleIntent
        case .battleIntent: next = .battleResourcesAndSpells
        case .battleResourcesAndSpells: next = .battleInput
        case .battleInput: next = .battleLogAndEndTurn
        case .battleLogAndEndTurn: next = nil
        default: next = nil
        }
        gameSession.send(.completeTutorialStep(step: step, next: next))
        if let next {
            battleTutorialStep = recordsBattleCoach(for: next)
        } else {
            gameSession.send(.completeTutorial(.recordsBattleBasics))
            battleTutorialStep = nil
        }
    }

    private func skipBattleTutorial() {
        gameSession.send(.skipTutorial(.recordsBattleBasics))
        battleTutorialStep = nil
    }

    private var keepsBattleOutcomeMusic: Bool {
        if gameSession.battleState?.phase == .defeat {
            return true
        }

        if let stage = gameSession.progress.expansion?.stage {
            return stage == .residualDefeated || stage == .bossDefeated
        }
        switch gameSession.progress.currentScene {
        case .floor9RecordsDefeated,
             .floor8ResidualDefeated,
             .floor8AdministratorDefeated:
            return true
        default:
            return false
        }
    }

    private var isPresentationReady: Bool {
        guard let floorSceneID = gameSession.presentation.floorSceneID else { return true }
        return sceneController.isReady(
            sceneID: floorSceneID,
            cameraPreset: gameSession.presentation.cameraPreset
        )
    }

    private var isTimingGameplay: Bool {
        isPresentationReady && !isBossSweepSuspended && !isEndingPresentation
            && gameCenter.authenticationRequest == nil
    }

    private var isDialoguePresentation: Bool {
        if case .narrative = gameSession.presentation.experience { return true }
        return false
    }

    private var isEndingPresentation: Bool {
        if case .narrative(.towerHandoff) = gameSession.presentation.experience { return true }
        return false
    }

    private var isNarrativePresentation: Bool {
        if let stage = gameSession.progress.expansion?.stage, [.reward, .recordReward].contains(stage) { return true }
        switch gameSession.presentation.experience {
        case .narrative, .reward:
            return true
        default:
            return false
        }
    }

    private var showsRewardLearningTopBar: Bool {
        if let stage = gameSession.progress.expansion?.stage, [.reward, .recordReward].contains(stage) { return isRewardLearningInputActive }
        guard case .reward = gameSession.presentation.experience else { return false }
        return isRewardLearningInputActive
    }

    private var showsFloor10Opening: Bool {
        gameSession.progress.currentScene == .floor10MeetingRoom
            && gameSession.progress.tutorialProgress.shouldPresent(.floor10Intro)
    }

    private var descentTopHUDConfiguration: DescentTopHUDConfiguration? {
        if let current = gameSession.progress.expansion, current.stage == .descent {
            return DescentTopHUDConfiguration(areaTitle: "제\(current.floorNumber)층 · \(current.areaName)", inspectionTitle: current.isLowerFloor ? "삼중 문양 검수" : "이중 문양 검수")
        }
        if gameSession.progress.currentScene == .floor10DescentDoor {
            return DescentTopHUDConfiguration(
                areaTitle: "제10층 · 승인 관리 구역",
                inspectionTitle: "단일 문양 검수"
            )
        }

        guard case let .descent(floor) = gameSession.presentation.experience else {
            return nil
        }

        switch floor {
        case .floor10:
            return DescentTopHUDConfiguration(
                areaTitle: "제10층 · 승인 관리 구역",
                inspectionTitle: "단일 문양 검수"
            )
        case .floor9:
            return DescentTopHUDConfiguration(
                areaTitle: "제9층 · 기록 관리 구역",
                inspectionTitle: "이중 문양 검수"
            )
        case .floor8:
            return DescentTopHUDConfiguration(
                areaTitle: "제8층 · 관측 관리 구역",
                inspectionTitle: "이중 문양 검수"
            )
        case .floor7:
            return DescentTopHUDConfiguration(
                areaTitle: "제7층 · 미확인 구역",
                inspectionTitle: "봉인 문양 검수"
            )
        }
    }

    private var topBar: some View {
        ZStack {
            DAColor.background.opacity(0.96)

            GeometryReader { proxy in
                Image("SharedTopHUDRail")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .opacity(0.9)
                    .allowsHitTesting(false)
            }

            if let battle = gameSession.battleState {
                battleTopBarControls(battle)
            } else {
                defaultTopBarControls
            }
        }
        .frame(height: topBarHeight)
        .clipped()
        .background {
            DAColor.background
                .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SharedHUDPalette.brass.opacity(0.45))
                .frame(height: 1)
        }
    }

    private var defaultTopBarControls: some View {
        GeometryReader { proxy in
            let leftHUDPlateCenter = topHUDRailPoint(
                sourcePoint: leftHUDPlateSourceCenter,
                in: proxy.size
            )
            let rightHUDPlateCenter = topHUDRailPoint(
                sourcePoint: rightHUDPlateSourceCenter,
                in: proxy.size
            )
            let topHUDCenterY = (leftHUDPlateCenter.y + rightHUDPlateCenter.y) / 2
            let sideLabelWidth = min(max(proxy.size.width * 0.2, 190), 270)
            let buttonHalfWidth = topBarButtonHitWidth / 2
            let topHUDConfiguration = descentTopHUDConfiguration
            let sideGap = max(14, proxy.size.width * 0.012)
                + (topHUDConfiguration?.sideGapAdjustment ?? 0)

            ZStack {
                if let configuration = topHUDConfiguration {
                    descentGateTitle
                        .frame(width: min(proxy.size.width * 0.36, 460), height: 72)
                        .position(
                            x: proxy.size.width * 0.5,
                            y: topHUDCenterY
                        )

                    descentAreaLabel(configuration.areaTitle)
                        .frame(width: sideLabelWidth, alignment: .leading)
                        .position(
                            x: leftHUDPlateCenter.x
                                + buttonHalfWidth
                                + sideGap
                                + (sideLabelWidth / 2),
                            y: topHUDCenterY
                        )

                    Text(configuration.inspectionTitle)
                    .font(.system(size: 15, weight: .medium, design: .serif))
                    .foregroundStyle(SharedHUDPalette.title.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .frame(width: sideLabelWidth, alignment: .trailing)
                    .position(
                        x: rightHUDPlateCenter.x
                            - buttonHalfWidth
                            - sideGap
                            - configuration.inspectionGapAdjustment
                            - (sideLabelWidth / 2),
                        y: topHUDCenterY
                    )
                } else {
                    FloorTitleAssetView(
                        floor: gameSession.progress.currentFloor,
                        size: .standard,
                        floorNumber: gameSession.progress.displayedFloorNumber
                    )
                    .frame(width: min(proxy.size.width * 0.54, 560), height: 72)
                    .position(
                        x: proxy.size.width * 0.5,
                        y: topHUDCenterY
                    )
                }

                topBarButton(systemImage: "pause.fill") {
                    presentPauseMenu()
                }
                .help("일시정지")
                .accessibilityLabel("일시정지")
                .position(
                    x: leftHUDPlateCenter.x,
                    y: leftHUDPlateCenter.y
                )

                topBarButton(systemImage: "gearshape") {
                    presentSettings()
                }
                .help("설정")
                .accessibilityLabel("설정")
                .position(
                    x: rightHUDPlateCenter.x,
                    y: rightHUDPlateCenter.y
                )
            }
        }
    }

    private var descentGateTitle: some View {
        Image("SharedDescentGateTitle")
            .resizable()
            .scaledToFit()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("층 이동 봉인문")
    }

    private func descentAreaLabel(_ title: String) -> some View {
        HStack(spacing: 9) {
            Image("SharedDescentGateSymbol")
                .resizable()
                .scaledToFit()
                .frame(width: 34, height: 44)

            Text(title)
                .font(.system(size: 15, weight: .medium, design: .serif))
                .foregroundStyle(SharedHUDPalette.title.opacity(0.86))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    private func battleTopBarControls(_ battle: BattleState) -> some View {
        GeometryReader { proxy in
            let leftHUDPlateCenter = topHUDRailPoint(
                sourcePoint: leftHUDPlateSourceCenter,
                in: proxy.size
            )
            let rightHUDPlateCenter = topHUDRailPoint(
                sourcePoint: rightHUDPlateSourceCenter,
                in: proxy.size
            )
            let topHUDCenterY = (leftHUDPlateCenter.y + rightHUDPlateCenter.y) / 2
            let buttonHalfWidth = topBarButtonHitWidth / 2
            let leftPauseRightX = leftHUDPlateCenter.x + buttonHalfWidth
            let battleTrailingPadding = leftPauseRightX + battlePlateToStatusSpacing
            let playerStatusLeadingX = proxy.size.width * battlePlayerStatusLeadingRatio
            let statusAreaWidth = max(
                proxy.size.width - playerStatusLeadingX - battleTrailingPadding,
                0
            )
            let statusAreaCenterX = playerStatusLeadingX + (statusAreaWidth / 2)
            let statusAreaHeight = min(proxy.size.height * 0.82, 92)

            ZStack {
                BattleTopHUDView(
                    battle: battle,
                    floor: gameSession.progress.currentFloor,
                    enemyToNextActionSpacing: battlePlateToStatusSpacing,
                    floorNumber: gameSession.progress.displayedFloorNumber
                )
                .frame(
                    width: statusAreaWidth,
                    height: statusAreaHeight,
                    alignment: .center
                )
                .position(
                    x: statusAreaCenterX,
                    y: topHUDCenterY
                )

                topBarButton(systemImage: "pause.fill") {
                    presentPauseMenu()
                }
                .help("일시정지")
                .accessibilityLabel("일시정지")
                .position(
                    x: leftHUDPlateCenter.x,
                    y: leftHUDPlateCenter.y
                )

                topBarButton(systemImage: "gearshape") {
                    presentSettings()
                }
                .help("설정")
                .accessibilityLabel("설정")
                .position(
                    x: rightHUDPlateCenter.x,
                    y: rightHUDPlateCenter.y
                )
            }
        }
    }

    private func topHUDRailPoint(
        sourcePoint: CGPoint,
        in destinationSize: CGSize
    ) -> CGPoint {
        let scale = max(
            destinationSize.width / topHUDRailSourceSize.width,
            destinationSize.height / topHUDRailSourceSize.height
        )
        let scaledSize = CGSize(
            width: topHUDRailSourceSize.width * scale,
            height: topHUDRailSourceSize.height * scale
        )
        let cropOffset = CGPoint(
            x: (scaledSize.width - destinationSize.width) / 2,
            y: (scaledSize.height - destinationSize.height) / 2
        )

        return CGPoint(
            x: sourcePoint.x * scale - cropOffset.x,
            y: sourcePoint.y * scale - cropOffset.y
        )
    }

    private func topBarButton(
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(SharedHUDPalette.icon)
                .frame(
                    width: topBarButtonHitWidth,
                    height: topBarButtonHitHeight
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func presentPauseMenu() {
        gameFeedback.playInterface(.select, settings: appSettings.settings)
        isShowingPauseMenu = true
    }

    private func presentSettings() {
        gameFeedback.playInterface(.select, settings: appSettings.settings)
        isShowingSettings = true
    }

    // Keep the encounter command pending until the room reveal has restored the
    // actual battle camera. The token invalidates stale completions after travel/exit.
    private func finishNarrative(_ sequence: BossNarrativeSequence) -> Bool {
        guard pendingBossSweep == nil,
              gameSession.presentation.experience == .narrative(sequence) else { return false }
        guard let floor = sequence.bossRoomSweepFloor else {
            return advanceAfterNarrative(sequence)
        }
        let id = UUID()
        bossSweepID = id
        pendingBossSweep = sequence
        synchronizeBossSweepSuspension()
        bossSweepTask = Task { @MainActor in
            let completed = await sceneController.playBossRoomSweep(
                floor: floor,
                reducedMotion: appSettings.reducedMotion || systemReduceMotion
            )
            guard !Task.isCancelled, bossSweepID == id else { return }
            bossSweepTask = nil
            bossSweepID = nil
            pendingBossSweep = nil
            guard gameSession.presentation.experience == .narrative(sequence) else { return }
            // A failed handoff must wait for an explicit retry, not repeatedly
            // replay the dialogue/camera and write again with auto-advance.
            if !completed || !advanceAfterNarrative(sequence) {
                isNarrativeAutoAdvanceEnabled = false
            }
        }
        return true // The stable host now owns the camera handoff.
    }

    @discardableResult
    private func advanceAfterNarrative(_ sequence: BossNarrativeSequence) -> Bool {
        switch sequence {
        case .towerHandoff:
            onExit()
            return true
        case .expansion: return gameSession.sendChecked(.advanceExpansion)
        case .floor9Encounter: return gameSession.sendChecked(.beginRecordsBattle)
        case .floor9Defeated: return gameSession.sendChecked(.continueAfterRecordsDefeat)
        case .floor8ResidualEncounter: return gameSession.sendChecked(.beginResidualBattle)
        case .floor8ResidualDefeated: return gameSession.sendChecked(.continueAfterResidualDefeat)
        case .floor8AdministratorEncounter: return gameSession.sendChecked(.beginAdministratorBattle)
        case .floor8AdministratorDefeated: return gameSession.sendChecked(.continueAfterAdministratorDefeat)
        }
    }

    private func synchronizeBossSweepSuspension() {
        sceneController.setBossRoomSweepSuspended(isBossSweepSuspended)
        sceneController.setDescentOpeningSuspended(isBossSweepSuspended)
        sceneController.setRewardPresentationSuspended(isBossSweepSuspended)
    }

    private var isBossSweepSuspended: Bool {
        isViewportBlocked || isShowingPauseMenu || isShowingSettings || retryLoadingPresentation != nil || scenePhase != .active
    }

    private func cancelBossSweep() {
        bossSweepID = nil
        bossSweepTask?.cancel()
        bossSweepTask = nil
        sceneController.cancelBossRoomSweep()
        pendingBossSweep = nil
    }

    private func bossSweepControls(floor: Int) -> some View {
        VStack {
            HStack {
                Button(action: presentPauseMenu) {
                    Image(systemName: "pause.fill").frame(minWidth: 32, minHeight: 32)
                }
                    .accessibilityLabel("일시정지")
                    .accessibilityIdentifier("bossSweep.pause")
                Spacer()
                Text("제\(floor)층")
                    .font(.system(.callout, design: .serif))
                    .foregroundStyle(DAColor.gold)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.72), in: Capsule())
                Spacer()
                Button(action: presentSettings) {
                    Image(systemName: "gearshape").frame(minWidth: 32, minHeight: 32)
                }
                    .accessibilityLabel("설정")
                    .accessibilityIdentifier("bossSweep.settings")
            }
            .font(.title3)
            .buttonStyle(.borderedProminent)
            .tint(.black.opacity(0.72))
            .foregroundStyle(DAColor.gold)
            Spacer()
            HStack {
                Spacer()
                Button("건너뛰기", systemImage: "forward.end") {
                    sceneController.skipBossRoomSweep()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.black.opacity(0.72))
                .foregroundStyle(DAColor.gold)
                .accessibilityHint("전투 화면으로 이동")
                .accessibilityIdentifier("bossSweep.skip")
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, 22)
        .background(Color.clear.contentShape(Rectangle()).onTapGesture {})
        .disabled(isBossSweepSuspended)
    }

    @ViewBuilder
    private var sceneView: some View {
        switch gameSession.presentation.experience {
        case .floor10Tutorial:
            Floor10TutorialView(
                sceneController: sceneController,
                retryLoadingPresentation: $retryLoadingPresentation
            )
        case .floor9Entrance:
            Floor9EntranceView(sceneController: sceneController, onPrepareEntry: { showPreparation(.records) })
        case .narrative(.towerHandoff):
            EndingSequenceView(
                isAutoAdvanceEnabled: $isNarrativeAutoAdvanceEnabled,
                onPause: presentPauseMenu,
                onSettings: presentSettings,
                onFinished: onExit
            )
        case let .narrative(sequence):
            BossNarrativeView(
                sequence: sequence,
                isAutoAdvanceEnabled: $isNarrativeAutoAdvanceEnabled
            ) {
                finishNarrative(sequence)
            }
            .id(sequence.backgroundAsset)
            .onAppear {
                sceneController.setLimitedCameraInteractionEnabled(false)
                sceneController.setActorMotionSuspended(true)
            }
            .onDisappear { sceneController.setActorMotionSuspended(false) }
        case .battle:
            BattleView(
                realityController: sceneController,
                restartLoadingPresentation: $retryLoadingPresentation,
                onRestartBattle: beginEncounterRestart
            )
        case let .reward(floor):
            RewardSelectionView(
                floor: floor,
                sceneController: sceneController,
                isLearningInputActive: $isRewardLearningInputActive
            )
        case .floor8Exploration:
            Floor8ExplorationView(
                sceneController: sceneController,
                onPrepareResidualEntry: { showPreparation(.residual) },
                onPrepareAdministratorEntry: { showPreparation(.administrator) }
            )
        case let .descent(floor):
            if floor == .floor9 {
                Floor9DescentDoorView(
                    sceneController: sceneController,
                    retryLoadingPresentation: $retryLoadingPresentation
                )
            } else {
                Floor8DescentDoorView(
                    sceneController: sceneController,
                    retryLoadingPresentation: $retryLoadingPresentation
                )
            }
        case .completion:
            ExpansionFlowView(sceneController: sceneController, retryLoadingPresentation: $retryLoadingPresentation, onExit: onExit, onRestartBattle: beginEncounterRestart, learningInputActive: $isRewardLearningInputActive)
                .id("\(gameSession.progress.expansion?.floorNumber ?? 7)-\(gameSession.progress.expansion?.stage == .entrance ? "preparation" : (gameSession.progress.expansion?.stage.rawValue ?? "preparation"))")
        }
    }
}

private extension CheckpointID {
    var loadingContext: LoadingScreenContext {
        if let destination = expansionDestination { return .expansion(destination.floorNumber) }
        return switch self {
        case .floor10Start:
            .floor10
        case .floor10Complete, .recordsBattle, .recordsDefeated:
            .floor9
        case .floor8Start, .residualBattle, .residualDefeated,
             .observationBattle, .observationDefeated, .demoComplete:
            .floor8
        default: .expansion(7)
        }
    }
}

private struct DescentTopHUDConfiguration {
    let areaTitle: String
    let inspectionTitle: String
    let sideGapAdjustment: CGFloat
    let inspectionGapAdjustment: CGFloat

    init(
        areaTitle: String,
        inspectionTitle: String,
        sideGapAdjustment: CGFloat = 10,
        inspectionGapAdjustment: CGFloat = 12
    ) {
        self.areaTitle = areaTitle
        self.inspectionTitle = inspectionTitle
        self.sideGapAdjustment = sideGapAdjustment
        self.inspectionGapAdjustment = inspectionGapAdjustment
    }
}

private struct EndingSequenceView: View {
    @EnvironmentObject private var gameSession: GameSessionStore
    @Binding var isAutoAdvanceEnabled: Bool
    let onPause: () -> Void
    let onSettings: () -> Void
    let onFinished: () -> Void

    @State private var hasFinishedHandoff = false
    @State private var showsClearResult = false

    var body: some View {
        Group {
            if showsClearResult {
                ActOneClearResultView(clear: gameSession.currentActOneClear,
                                      bestCentiseconds: gameSession.actOneRecords.bestCentiseconds,
                                      onClose: onFinished)
            } else if hasFinishedHandoff {
                EndingCreditsView { showsClearResult = true }
            } else {
                BossNarrativeView(sequence: .towerHandoff, isAutoAdvanceEnabled: $isAutoAdvanceEnabled) {
                    hasFinishedHandoff = true
                    return true
                }
            }
        }
        .navigationTitle(showsClearResult ? "완주 결과" : (hasFinishedHandoff ? EndingCreditsCatalog.title : "인계 기록"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.black, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: onPause) { Image(systemName: "pause.fill") }
                    .help("일시정지")
                    .accessibilityLabel("일시정지")
                    .accessibilityIdentifier("ending.pause")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onSettings) { Image(systemName: "gearshape") }
                    .help("설정")
                    .accessibilityLabel("설정")
                    .accessibilityIdentifier("ending.settings")
            }
        }
        .tint(DAColor.gold)
    }
}

private struct BossNarrativeView: View {
    @EnvironmentObject private var appSettings: AppSettings
    @Environment(\.isGlyphInputSuspended) private var isSuspended
    @ScaledMetric(relativeTo: .largeTitle) private var towerTitleWidth: CGFloat = 290

    let sequence: BossNarrativeSequence
    @Binding var isAutoAdvanceEnabled: Bool
    let onFinished: () -> Bool

    @State private var dialogueIndex = 0
    @State private var revealedCharacterCount = 0
    @State private var completion = NarrativeCompletion()
    @State private var revealingDialogueIndex = -1

    var body: some View {
        ZStack {
            Button(action: advance) {
                ZStack {
                    GeometryReader { proxy in
                        Image(decorative: sequence.backgroundAsset)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .overlay {
                                if sequence == .towerHandoff {
                                    let titleWidth = min(towerTitleWidth, proxy.size.width * 0.82, proxy.size.height * 0.8)
                                    ZStack {
                                        Color.black.opacity(0.32)
                                        VStack(spacing: 20) {
                                            Text("다음 탑").font(.title2)
                                            Image("FloorTitle10")
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: titleWidth, height: titleWidth * 0.28)
                                                .clipped()
                                                .accessibilityLabel("제10층")
                                        }
                                        .foregroundStyle(DAColor.gold)
                                        .shadow(color: .black, radius: 4)
                                        .frame(width: proxy.size.width, height: proxy.size.height * 0.65)
                                    }
                                }
                            }
                            .allowsHitTesting(false)
                    }
                    .background(.black)

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.12), .black.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(currentDialogue.speaker). \(currentDialogue.text)")
            .accessibilityHint(dialogueIndex == sequence.dialogues.count - 1 ? sequence.finalAccessibilityHint : "다음 대화")

            VStack(spacing: 8) {
                Spacer()
                dialoguePanel
                recordCounter
            }
            .padding(.horizontal, 68)
            .padding(.bottom, 22)
            .allowsHitTesting(false)

            GeometryReader { proxy in
                autoAdvanceControl
                    .position(
                        x: proxy.size.width - 157,
                        y: proxy.size.height - 225
                    )
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .task(id: "\(dialogueIndex)-\(isSuspended)") {
            await revealCurrentDialogue()
        }
        .task(id: autoAdvanceTaskID) {
            await scheduleAutoAdvanceIfNeeded()
        }
    }

    private var dialoguePanel: some View {
        ZStack(alignment: .leading) {
            Image("BossDialoguePanel")
                .resizable()
                .scaledToFill()
                .frame(height: 148)
                .clipped()
                .shadow(
                    color: isProtagonistDialogue
                        ? BossNarrativePalette.protagonistAccent.opacity(0.3)
                        : .clear,
                    radius: 9
                )

            if isProtagonistDialogue {
                LinearGradient(
                    colors: [
                        BossNarrativePalette.protagonistPanel.opacity(0.5),
                        BossNarrativePalette.protagonistAccent.opacity(0.16),
                        .clear
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .blendMode(.screen)
                .mask {
                    Image("BossDialoguePanel")
                        .resizable()
                        .scaledToFill()
                        .frame(height: 148)
                        .clipped()
                }
                .allowsHitTesting(false)
            }

            VStack(alignment: .leading, spacing: 14) {
                Text(currentDialogue.speaker)
                    .font(.system(size: 17, weight: .semibold, design: .serif))
                    .foregroundStyle(currentSpeakerColor)

                ZStack(alignment: .topLeading) {
                    Text(currentDialogue.text)
                        .opacity(0)
                        .accessibilityHidden(true)

                    Text(revealedDialogueText)
                }
                    .font(.system(size: 20, weight: .regular, design: .serif))
                    .foregroundStyle(currentDialogueColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .id(dialogueIndex)
            .transition(.opacity)
            .padding(.leading, 58)
            .padding(.trailing, 190)

            HStack(spacing: 10) {
                Text("탭하여 계속")
                    .font(.caption)
                    .foregroundStyle(BossNarrativePalette.prompt)

                Image(systemName: "diamond.fill")
                    .font(.caption)
                    .foregroundStyle(currentSpeakerColor)
                    .shadow(color: currentSpeakerColor, radius: 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 34)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, minHeight: 148, maxHeight: 148)
    }

    private var autoAdvanceControl: some View {
        Button {
            withAnimation(.easeInOut(duration: appSettings.reducedMotion ? 0 : 0.18)) {
                isAutoAdvanceEnabled.toggle()
            }
        } label: {
            HStack(spacing: 9) {
                if isAutoAdvanceEnabled {
                    AutoAdvanceSpinner(reducedMotion: appSettings.reducedMotion)
                } else {
                    Image(systemName: "hand.tap")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 22, height: 22)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("자동 진행")
                        .font(.system(size: 13, weight: .semibold, design: .serif))
                    Text(isAutoAdvanceEnabled ? "켜짐" : "꺼짐 · 수동")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(BossNarrativePalette.prompt)
                }
            }
            .foregroundStyle(isAutoAdvanceEnabled ? BossNarrativePalette.speaker : BossNarrativePalette.dialogue)
            .frame(width: 142, height: 42)
            .background(Color.black.opacity(0.62))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(
                        isAutoAdvanceEnabled
                            ? BossNarrativePalette.speaker.opacity(0.72)
                            : BossNarrativePalette.counter.opacity(0.5),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("대화 자동 진행")
        .accessibilityValue(isAutoAdvanceEnabled ? "켜짐" : "꺼짐")
        .accessibilityHint(isAutoAdvanceEnabled ? "두 번 탭하여 수동 진행으로 전환" : "두 번 탭하여 자동 진행 켜기")
    }

    private var recordCounter: some View {
        HStack(spacing: 9) {
            Image(systemName: "sparkle")
                .font(.caption2)
            Text("\(sequence.recordTitle)  \(dialogueIndex + 1) / \(sequence.dialogues.count)")
                .font(.caption.monospaced())
            Image(systemName: "sparkle")
                .font(.caption2)
        }
        .foregroundStyle(BossNarrativePalette.counter)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 4)
    }

    private var currentDialogue: NarrativeDialogue {
        sequence.dialogues[dialogueIndex]
    }

    private var isProtagonistDialogue: Bool {
        currentDialogue.speaker == "주인공"
    }

    private var currentSpeakerColor: Color {
        isProtagonistDialogue
            ? BossNarrativePalette.protagonistAccent
            : BossNarrativePalette.speaker
    }

    private var currentDialogueColor: Color {
        isProtagonistDialogue
            ? BossNarrativePalette.protagonistDialogue
            : BossNarrativePalette.dialogue
    }

    private var revealedDialogueText: String {
        String(currentDialogue.text.prefix(revealedCharacterCount))
    }

    private var isDialogueFullyRevealed: Bool {
        revealedCharacterCount >= currentDialogue.text.count
    }

    private var autoAdvanceTaskID: String {
        "\(dialogueIndex)-\(isAutoAdvanceEnabled)-\(isDialogueFullyRevealed)-\(isSuspended)-\(completion.hasFinished)"
    }

    private var autoAdvanceDelay: Duration {
        let readingTime = min(max(Double(currentDialogue.text.count) * 0.025, 0.7), 1.5)
        return .seconds(2.2 + readingTime)
    }

    @MainActor
    private func revealCurrentDialogue() async {
        guard !isSuspended else { return }
        let scheduledIndex = dialogueIndex
        let characters = Array(currentDialogue.text)
        if revealingDialogueIndex != dialogueIndex {
            revealingDialogueIndex = dialogueIndex
            revealedCharacterCount = 0
        }
        if appSettings.reducedMotion {
            revealedCharacterCount = characters.count
            return
        }

        for (index, character) in characters.enumerated().dropFirst(revealedCharacterCount) {
            guard !Task.isCancelled, !isSuspended, scheduledIndex == dialogueIndex else { return }
            revealedCharacterCount = index + 1

            guard index < characters.count - 1 else { continue }
            do {
                try await Task.sleep(for: typewriterDelay(after: character))
            } catch {
                return
            }
        }
    }

    private func typewriterDelay(after character: Character) -> Duration {
        switch character {
        case ".", "!", "?", "…":
            .milliseconds(105)
        case ",", "·":
            .milliseconds(58)
        case " ":
            .milliseconds(14)
        default:
            .milliseconds(29)
        }
    }

    @MainActor
    private func scheduleAutoAdvanceIfNeeded() async {
        guard isAutoAdvanceEnabled, isDialogueFullyRevealed, !isSuspended, !completion.hasFinished else { return }
        let scheduledIndex = dialogueIndex

        do {
            try await Task.sleep(for: autoAdvanceDelay)
        } catch {
            return
        }

        guard !Task.isCancelled,
              isAutoAdvanceEnabled, !isSuspended, !completion.hasFinished,
              scheduledIndex == dialogueIndex else { return }
        advance()
    }

    private func advance() {
        guard !completion.hasFinished, !isSuspended else { return }
        guard dialogueIndex < sequence.dialogues.count - 1 else {
            if !completion.finish(using: onFinished) {
                isAutoAdvanceEnabled = false
            }
            return
        }

        let nextDialogueIndex = dialogueIndex + 1
        revealedCharacterCount = appSettings.reducedMotion
            ? sequence.dialogues[nextDialogueIndex].text.count
            : 0

        withAnimation(.easeInOut(duration: appSettings.reducedMotion ? 0 : 0.2)) {
            dialogueIndex = nextDialogueIndex
        }
    }
}

private struct AutoAdvanceSpinner: View {
    let reducedMotion: Bool

    @State private var rotation = 0.0

    var body: some View {
        ZStack {
            Circle()
                .stroke(BossNarrativePalette.speaker.opacity(0.2), lineWidth: 2)

            Circle()
                .trim(from: 0.08, to: 0.76)
                .stroke(
                    BossNarrativePalette.speaker,
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )

            Image(systemName: "arrowtriangle.forward.fill")
                .font(.system(size: 5, weight: .bold))
                .offset(x: 8.5, y: -3.5)
        }
        .frame(width: 22, height: 22)
        .rotationEffect(.degrees(rotation))
        .shadow(color: BossNarrativePalette.speaker.opacity(0.55), radius: 4)
        .onAppear {
            guard !reducedMotion else { return }
            withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) {
                rotation = 360
            }
        }
    }
}

private extension BossNarrativeSequence {
    var bossRoomSweepFloor: Int? {
        switch self {
        case .floor9Encounter: 9
        case .floor8AdministratorEncounter: 8
        case let .expansion(narrative) where narrative.isBoss && !narrative.isDefeated:
            narrative.floorNumber
        default: nil
        }
    }

    var backgroundAsset: String {
        switch self {
        case .towerHandoff: "TowerHandoff"
        case let .expansion(narrative): narrative.backgroundAsset
        case .floor9Encounter: "Floor9AdministratorEncounter"
        case .floor9Defeated: "Floor9AdministratorDefeated"
        case .floor8ResidualEncounter: "Floor8ResidualEncounter"
        case .floor8ResidualDefeated: "Floor8ResidualDefeated"
        case .floor8AdministratorEncounter: "Floor8AdministratorEncounter"
        case .floor8AdministratorDefeated: "Floor8AdministratorDefeated"
        }
    }

    var recordTitle: String {
        switch self {
        case .towerHandoff: "인계 기록"
        case let .expansion(narrative): narrative.recordTitle
        case .floor9Encounter, .floor8ResidualEncounter, .floor8AdministratorEncounter: "조우 기록"
        case .floor9Defeated, .floor8ResidualDefeated, .floor8AdministratorDefeated: "처치 기록"
        }
    }

    var finalAccessibilityHint: String {
        if bossRoomSweepFloor != nil { return "보스방 전경을 본 뒤 전투 시작" }
        return switch self {
        case .towerHandoff: "하강 기록 크레딧으로 이동"
        case let .expansion(narrative): narrative.finalAccessibilityHint
        case .floor9Encounter, .floor8ResidualEncounter, .floor8AdministratorEncounter: "전투 시작"
        case .floor9Defeated: "두루마리 선택으로 이동"
        case .floor8ResidualDefeated: "관측 본실 봉인문으로 이동"
        case .floor8AdministratorDefeated: "두루마리 선택으로 이동"
        }
    }

    var dialogues: [NarrativeDialogue] {
        switch self {
        case .towerHandoff: LowerFloorNarrativeCatalog.ending
        case let .expansion(narrative): narrative.dialogues
        case .floor9Encounter:
            [
                .init(speaker: "기록 관리자", text: "“하강 승인서에 서명이 없군. 절차를 다시 밟도록.”"),
                .init(speaker: "기록 관리자", text: "“성명 조회 실패. 기억침식 대상 가능성 있음.”"),
                .init(speaker: "기록 관리자", text: "“대상을 신규 기록으로 분류합니다. 분류 완료 후—말소합니다.”")
            ]
        case .floor9Defeated:
            [
                .init(speaker: "기록 관리자", text: "“기록 복원 불가. 말소 절차를… 종료합니다.”"),
                .init(speaker: "기록 관리자", text: "“당신의 필체가 남아 있습니다. 최초 승인자와… 일치…”"),
                .init(speaker: "주인공", text: "“최초 승인자… 내가 이 절차를 승인했다는 뜻인가.”")
            ]
        case .floor8ResidualEncounter:
            [
                .init(speaker: "관측 잔류체", text: "“관… 측… 초점… 불일치… 대상… 없음… 그런데… 왜… 보이지…?”")
            ]
        case .floor8ResidualDefeated:
            [
                .init(speaker: "관측 잔류체", text: "“초점… 붕괴… 관측… 실패… 좌표… 전송… 불가…”")
            ]
        case .floor8AdministratorEncounter:
            [
                .init(speaker: "관측 관리자", text: "“관측 기준점 고정. 미등록 하강자의 진입을 확인했습니다.”"),
                .init(speaker: "관측 관리자", text: "“대상의 현재 좌표와 관측 기록이 일치하지 않습니다. 오염 변수로 재분류합니다.”"),
                .init(speaker: "관측 관리자", text: "“관측 차폐막을 전개합니다. 기준에서 벗어난 존재는—시야에서 제거합니다.”")
            ]
        case .floor8AdministratorDefeated:
            [
                .init(speaker: "관측 관리자", text: "“관측 기준점 붕괴… 차폐 절차를 유지할 수 없습니다.”"),
                .init(speaker: "관측 관리자", text: "“최초 관측 기록 복원… 관측자 식별값이 당신과… 일치합니다.”"),
                .init(speaker: "주인공", text: "“최초 관측자… 승인하기 전부터 내가 제0균열을 보고 있었다는 건가.”")
            ]
        }
    }
}

private enum BossNarrativePalette {
    static let speaker = Color(red: 190 / 255, green: 142 / 255, blue: 1)
    static let dialogue = Color(red: 232 / 255, green: 229 / 255, blue: 224 / 255)
    static let protagonistAccent = Color(red: 94 / 255, green: 210 / 255, blue: 238 / 255)
    static let protagonistDialogue = Color(red: 218 / 255, green: 241 / 255, blue: 246 / 255)
    static let protagonistPanel = Color(red: 35 / 255, green: 122 / 255, blue: 158 / 255)
    static let prompt = Color(red: 166 / 255, green: 163 / 255, blue: 166 / 255)
    static let counter = Color(red: 196 / 255, green: 184 / 255, blue: 160 / 255)
}

private enum SharedHUDPalette {
    static let brass = Color(red: 184 / 255, green: 139 / 255, blue: 77 / 255)
    static let title = Color(red: 225 / 255, green: 202 / 255, blue: 164 / 255)
    static let icon = Color(red: 222 / 255, green: 216 / 255, blue: 202 / 255)
}

private enum PreparedLegacyBattle: String, Identifiable {
    case records, residual, administrator
    var id: String { rawValue }
    var preparationCompletionCommand: DemoCommand {
        switch self {
        case .records: .enterRecordsEncounter
        case .residual: .enterResidualEncounter
        case .administrator: .enterAdministratorEncounter
        }
    }
}
