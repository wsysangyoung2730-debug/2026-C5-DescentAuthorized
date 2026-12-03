import SwiftUI

private struct BattleUICombatantState {
    let name: String
    let hp: Int
    let maxHP: Int
    let normalBarrier: Int
    let absoluteBarrierCharges: Int

    init(_ combatant: CombatantState) {
        name = combatant.name
        hp = combatant.hp
        maxHP = combatant.maxHP
        normalBarrier = combatant.normalBarrier
        absoluteBarrierCharges = combatant.absoluteBarrierCharges
    }
}

private struct BattleUIResourceState {
    let mana: Double
    let maximumMana: Double
    let strokes: Int
    let maximumStrokes: Int
}

private struct BattleUISpellState: Identifiable {
    let spell: SpellDefinition
    let isSelected: Bool
    let isAffordable: Bool
    let isPermitted: Bool
    let canInteract: Bool

    var id: SpellID { spell.id }

    var visualState: BattleSpellCardVisualState {
        guard canInteract else { return .disabled }
        return isSelected ? .selected : .available
    }
}

private enum BattleSpellCardVisualState {
    case available
    case selected
    case disabled

    var overlayAssetName: String? {
        switch self {
        case .available: nil
        case .selected: "BattleCardFrameSelected"
        case .disabled: "BattleCardFrameDisabled"
        }
    }
}

private struct BattleFooterLayout {
    static let inset: CGFloat = 12
    static let cardSpacing: CGFloat = 8
    static let resourceHeight: CGFloat = 34
    static let rowSpacing: CGFloat = 8

    let logWidth: CGFloat
    let turnWidth: CGFloat
    let columnSpacing: CGFloat
    let handWidth: CGFloat
    let cardSize: CGSize

    var height: CGFloat {
        cardSize.height + Self.resourceHeight + Self.rowSpacing + 2 * Self.inset
    }

    init(contentWidth: CGFloat) {
        let width = max(0, contentWidth - 2 * Self.inset)
        logWidth = min(248, width * 0.18)
        turnWidth = min(184, width * 0.13)
        columnSpacing = min(16, width * 0.012)
        handWidth = max(0, width - logWidth - turnWidth - 2 * columnSpacing)

        // Keep the frame artwork at 3:4. Narrower hands scroll within their own column.
        let slots = CGFloat(LoadoutRules.maximumEquipped)
        let fittedWidth = (handWidth - (slots - 1) * Self.cardSpacing) / slots
        let cardWidth = min(132, max(100, fittedWidth))
        cardSize = CGSize(width: cardWidth, height: cardWidth * 4 / 3)
    }
}

private struct BattleTurnEndButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? DAColor.body : DAColor.secondary)
            .background {
                Image(backgroundAssetName(isPressed: configuration.isPressed))
                    .resizable()
            }
            .contentShape(Rectangle())
    }

    private func backgroundAssetName(isPressed: Bool) -> String {
        guard isEnabled else { return "BattleTurnEndDisabled" }
        return isPressed ? "BattleTurnEndPressed" : "BattleTurnEndDefault"
    }
}

private extension SpellDefinition {
    var battleCardFrameAssetName: String {
        switch category {
        case .attack: "BattleCardFrameAttack"
        case .defense: "BattleCardFrameDefense"
        case .dispel: "BattleCardFrameSeal"
        case .debuff: "BattleCardFrameSeal"
        }
    }

    var battleScrollBadgeAssetName: String {
        switch tier {
        case .worn: "BattleScrollBadgeWorn"
        case .engraved: "BattleScrollBadgeEngraved"
        case .sealed: "BattleScrollBadgeSealed"
        case .forbidden: "BattleScrollBadgeForbidden"
        }
    }

    var battleScrollTierTitle: String {
        switch tier {
        case .worn: "낡은 주문서"
        case .engraved: "각인 주문서"
        case .sealed: "봉인 주문서"
        case .forbidden: "금서"
        }
    }

    var battleEffectRangeTitle: String {
        compactEffectDescription
    }

    var battleCategoryTitle: String {
        switch category {
        case .attack: return "공격"
        case .defense: return "방어"
        case .dispel: return "해제"
        case .debuff: return "디버프"
        }
    }

    var battleDetailEffectTitle: String {
        if case .expansion = effect { return "주요 효과" }
        switch category {
        case .attack: return "피해"
        case .defense: return "방벽"
        case .dispel: return "해제 횟수"
        case .debuff: return "디버프"
        }
    }

    var battleDetailEffectValue: String {
        if case .expansion = effect { return compactEffectDescription }
        return "\(effect.range.lowerBound)~\(effect.range.upperBound)"
    }

    var battleDifficultyTitle: String {
        switch glyph.difficulty {
        case .easy: return "하"
        case .normal: return "중"
        case .hard: return "상"
        }
    }

    var battleRequiredPointTitle: String {
        guard let firstStroke = glyph.strokes.first else { return "-" }
        let nodes = firstStroke.requiredNodes.indices.map { "N\($0 + 1)" }
        return (["S"] + nodes + ["E"]).joined(separator: " · ")
    }

    var battleToleranceTitle: String {
        let tolerance = glyph.strokes
            .map { max($0.nodeRadius, $0.pathRadius) }
            .max() ?? 0
        return "±\(Int(tolerance.rounded()))%"
    }

    var battleDetailDescription: String {
        let metadata = SpellCatalog.metadata(for: id)
        return "\(metadata.effectSummary) \(metadata.usageNote)"
    }
}

private struct BattleUIPresentation {
    let phase: BattlePhase
    let turnNumber: Int
    let player: BattleUICombatantState
    let enemy: BattleUICombatantState
    let resources: BattleUIResourceState
    let currentEnemyIntent: EnemyAction?
    let activeErasureZones: [ErasureZone]
    let castsThisTurn: [SpellID]
    let spells: [BattleUISpellState]
    let recentLogEntries: [String]

    var selectedSpell: SpellDefinition? {
        spells.first(where: \.isSelected)?.spell
    }
}

private struct BattleCameraHitRegion: Shape {
    let inputFrame: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        let excluded = inputFrame.intersection(rect)
        if !excluded.isNull && !excluded.isEmpty {
            path.addRect(excluded)
        }
        return path
    }
}

struct BattleView: View {
    @Environment(\.isGlyphInputSuspended) private var isInputSuspended
    @Environment(\.isGameSystemOverlayPresented) private var isSystemOverlayPresented
    @EnvironmentObject private var appSettings: AppSettings
    @EnvironmentObject private var gameFeedback: GameFeedbackManager
    @EnvironmentObject private var gameSession: GameSessionStore
    @ObservedObject var realityController: RealitySceneController
    @Binding var restartLoadingPresentation: SceneRetryLoadingPresentation?
    let onRestartBattle: () -> Void

    @State private var selectedSpellID: SpellID?
    @State private var selectedEffectTarget: ExpansionEffectTarget?
    @State private var enemyHitFlash = false
    @State private var playerHitFlash = false
    @State private var strongAttackFlash = false
    @State private var playerGuardFlash: RealityShieldState = .none
    @State private var enemyAttackIsStrong = false
    @State private var feedbackText: String?
    @State private var feedbackColor = Color.white
    @State private var feedbackIsEnemy = false
    @State private var enemyActionText: String?
    @State private var enemyActionArtwork = "focus"
    @State private var enemyActionTask: Task<Void, Never>?
    @State private var showsFirstTurnBriefing = false
    @State private var showsDamageOrder = false
    @State private var didExperienceAbsoluteBarrier = false
    @State private var enemyPulseTask: Task<Void, Never>?
    @State private var playerPulseTask: Task<Void, Never>?
    @State private var feedbackTask: Task<Void, Never>?
    @State private var battleLogEntries: [String] = []
    @State private var lastLoggedEventSequence: UInt64?
    @State private var previewMana: Double?
    @State private var previewStrokes: Int?
    @State private var detailedSpell: SpellDefinition?
    @State private var detailPressTask: Task<Void, Never>?
    @State private var pressedSpellID: SpellID?
    @State private var detailPressWasCancelled = false
    @State private var isCameraLooking = false
    @State private var isCameraZooming = false
    @State private var cameraLookTranslationOrigin: CGSize?
    @State private var isDefeatPanelVisible = false
    @State private var defeatPresentationTask: Task<Void, Never>?
    @State private var initializedEncounterIdentity: String?

    private var isRestartLoading: Bool {
        restartLoadingPresentation != nil
    }

    var body: some View {
        ZStack {
            if realitySceneID == nil, isExpansionBattle, let expansion = gameSession.progress.expansion {
                ExpansionBackdropView(
                    floorNumber: expansion.floorNumber,
                    isBoss: expansion.stage == .bossBattle,
                    residualIndex: expansion.residualIndex
                )
                .brightness(enemyHitFlash && !appSettings.reducedFlashes ? 0.07 : 0)
            } else if realitySceneID != nil {
                GeometryReader { proxy in
                    RadialGradient(
                        colors: [.clear, .black.opacity(0.24)],
                        center: .center,
                        startRadius: min(proxy.size.width, proxy.size.height) * 0.32,
                        endRadius: max(proxy.size.width, proxy.size.height) * 0.75
                    )
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            } else {
                battleBackground
            }

            if let battle = gameSession.battleState {
                battleContent(presentation(for: battle))
                    .disabled(gameSession.isCombatPresentationActive)
                    .overlay(alignment: .top) {
                        if battle.showsCombatStatus || feedbackText != nil || enemyActionText != nil {
                            ExpansionCombatStatusView(battle: battle, feedbackText: feedbackText, feedbackColor: feedbackColor, feedbackIsEnemy: feedbackIsEnemy, enemyActionText: enemyActionText, enemyActionArtwork: enemyActionArtwork, showsThreats: $showsDamageOrder)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        ExpansionPlayerStatusAuraView(battle: battle)
                            .padding(.trailing, 32).padding(.bottom, 208)
                    }
                    .accessibilityHidden(showsDamageOrder)
            } else {
                encounterStandby
            }

            if playerHitFlash || playerGuardFlash != .none {
                RadialGradient(
                    colors: [.clear, impactColor.opacity(appSettings.reducedFlashes ? 0.12 : 0.48)],
                    center: .center, startRadius: 160, endRadius: 650
                )
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                RoundedRectangle(cornerRadius: 28)
                    .stroke(impactColor.opacity(appSettings.reducedFlashes ? 0.18 : 0.65),
                            lineWidth: strongAttackFlash ? 5 : 2)
                    .padding(12)
                    .allowsHitTesting(false)
            }

            if let detailedSpell {
                spellDetailOverlay(detailedSpell)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    .zIndex(20)
            }

            if showsDamageOrder, let battle = gameSession.battleState {
                DamageResolutionOverlay(battle: battle) { showsDamageOrder = false }
                    .zIndex(24)
            }

            if let guide = absoluteBarrierGuide {
                ExpansionCombatGuideView(guide: guide).zIndex(26)
            }

            if showsFirstTurnBriefing {
                battleBriefing
                    .transition(.opacity)
            }

            if let battle = gameSession.battleState,
               battle.phase == .playerTurn, battle.expansion.needsSealChoice {
                sealChoiceOverlay(battle)
                    .zIndex(25)
            }

            if gameSession.battleState?.phase == .defeat,
               isDefeatPanelVisible {
                defeatOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    .zIndex(30)
            }

        }
        .environment(\.isGlyphInputSuspended, isInputSuspended || absoluteBarrierGuide != nil)
        .onChange(of: absoluteBarrierGuide != nil) { _, _ in synchronizePresentationSuspension() }
        .task(id: encounterIdentity) {
            gameFeedback.synchronizesProjectileAudio = realitySceneID != nil
            // SwiftUI restarts this task after dismissing a full-screen cover.
            // Keep the paused action, selected spell and log for the same encounter.
            guard initializedEncounterIdentity != encounterIdentity else {
                synchronizePresentationSuspension()
                return
            }
            initializedEncounterIdentity = encounterIdentity
            battleLogEntries = []
            lastLoggedEventSequence = nil
            previewMana = nil
            previewStrokes = nil
            detailedSpell = nil
            showsDamageOrder = false
            selectedSpellID = nil
            selectedEffectTarget = nil
            showsFirstTurnBriefing = false
            didExperienceAbsoluteBarrier = false
            clearTransientBattleEffects()
            startEncounterIfNeeded()
            appendBattleLog(
                gameSession.latestEvents,
                sequence: gameSession.eventSequence
            )
            selectAvailableSpell()
            if shouldShowFirstTurnBriefing,
               gameSession.battleState?.turnNumber == 1 {
                showsFirstTurnBriefing = true
            }
            if realitySceneID != nil {
                realityController.synchronizeCombatState(
                    gameSession.battleState,
                    reducedMotion: appSettings.reducedMotion
                )
                realityController.resetProgressionPresentation(reducedMotion: appSettings.reducedMotion)
                realityController.setBattleCameraInteractionEnabled(isBattleScene)
                if isBattleScene {
                    realityController.resetBattleCamera(animated: false)
                }
            }
            updateDefeatPresentation(for: gameSession.battleState?.phase)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--preview-damage-order") {
                showsDamageOrder = true
            }
            #endif
            synchronizePresentationSuspension()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--barrier-guide-diagnostics"), isObservationBattle {
                await runBarrierGuideDiagnostics()
            }
            #endif
        }
        .onChange(of: realityController.loadState) { _, state in
            if case .ready = state { enableBattleCameraIfAvailable() }
        }
        .onChange(of: gameSession.eventSequence) { _, _ in
            appendBattleLog(
                gameSession.latestEvents,
                sequence: gameSession.eventSequence
            )
            present(gameSession.latestEvents)
            selectAvailableSpell()
            autoFinishPlayerTurnIfNeeded()
            updateDefeatPresentation(for: gameSession.battleState?.phase)
        }
        .onChange(of: gameSession.isCombatPresentationActive) { _, active in
            if !active {
                selectAvailableSpell()
                autoFinishPlayerTurnIfNeeded()
                updateDefeatPresentation(for: gameSession.battleState?.phase)
            }
        }
        .onChange(of: showsDamageOrder) { _, _ in
            isCameraLooking = false
            isCameraZooming = false
            synchronizePresentationSuspension()
        }
        .onChange(of: isInputSuspended) { _, _ in
            synchronizePresentationSuspension()
        }
        .onDisappear {
            guard !isSystemOverlayPresented else { return }
            initializedEncounterIdentity = nil
            gameSession.cancelCombatPresentation()
            gameSession.setCombatPresentationSuspended(false)
            gameFeedback.synchronizesProjectileAudio = false
            enemyPulseTask?.cancel()
            playerPulseTask?.cancel()
            feedbackTask?.cancel()
            enemyActionTask?.cancel()
            enemyActionText = nil
            detailPressTask?.cancel()
            defeatPresentationTask?.cancel()
            defeatPresentationTask = nil
            isCameraLooking = false
            isCameraZooming = false
            cameraLookTranslationOrigin = nil
            isDefeatPanelVisible = false
            realityController.setBattleCameraInteractionEnabled(false)
        }
        .preferredColorScheme(.dark)
    }

    private func battleContent(_ presentation: BattleUIPresentation) -> some View {
        GeometryReader { proxy in
            let isDefeated = presentation.phase == .defeat
            let horizontalContentInset: CGFloat = 18
            let verticalContentInset: CGFloat = 10
            let contentWidth = max(0, proxy.size.width - (horizontalContentInset * 2))
            let footer = BattleFooterLayout(contentWidth: contentWidth)
            let bottomBarHeight = isDefeated ? 0 : footer.height
            let inputPanelWidth = min(520, max(390, contentWidth * 0.36))
            let inputPanelHeight = min(390, max(280, inputPanelWidth * 0.76))
            let stageHeight = max(0, proxy.size.height - verticalContentInset * 2 - bottomBarHeight)
            let inputPanelCenterY = min(
                stageHeight * 0.55,
                stageHeight - (inputPanelHeight / 2) - 12
            )
            let showsInputPad = presentation.phase == .playerTurn
                && !gameSession.isCombatPresentationActive
                && presentation.spells.contains { $0.isSelected && $0.canInteract }
            let inputFrame = showsInputPad ? CGRect(
                x: inputPanelX(availableWidth: contentWidth, panelWidth: inputPanelWidth) - inputPanelWidth / 2,
                y: inputPanelCenterY - inputPanelHeight / 2,
                width: inputPanelWidth, height: inputPanelHeight
            ) : .zero

            ZStack(alignment: .bottom) {
                enemyStage(presentation)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, bottomBarHeight)

                intentTutorialTarget(in: proxy, stageHeight: stageHeight)

                if !isDefeated {
                    if isBattleScene,
                       realitySceneID != nil,
                       realityController.isBattleCameraAdjusted {
                        battleCameraResetButton
                            .padding(.top, gameSession.battleState?.showsCombatStatus == true ? 90 : 14)
                            .padding(.trailing, 16)
                            .frame(
                                width: contentWidth,
                                height: max(stageHeight, 1),
                                alignment: .topTrailing
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                            .zIndex(4)
                    }

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: Color.black.opacity(0.16), location: 0.34),
                            .init(color: Color.black.opacity(0.68), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: bottomBarHeight + 74)
                    .allowsHitTesting(false)

                    if showsInputPad {
                        glyphInputPanel(presentation)
                            .frame(width: inputPanelWidth, height: inputPanelHeight)
                            .position(
                                x: inputPanelX(
                                    availableWidth: contentWidth,
                                    panelWidth: inputPanelWidth
                                ),
                                y: inputPanelCenterY
                            )
                    }

                    spellBar(presentation, layout: footer)
                        .padding(BattleFooterLayout.inset)

                    if isBattleScene, realitySceneID != nil {
                        // A sibling surface with a real hit-testing hole keeps
                        // camera recognizers out of the UIKit drawing touch stream.
                        battleCameraInteractionSurface(
                            viewportSize: CGSize(width: contentWidth, height: max(stageHeight, 1)),
                            inputFrame: inputFrame
                        )
                        .frame(width: contentWidth, height: max(stageHeight, 1))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(!isInputSuspended && !gameSession.isCombatPresentationActive
                                          && detailedSpell == nil && !showsFirstTurnBriefing && !showsDamageOrder)
                    }
                }
            }
            .overlay {
                Rectangle()
                    .stroke(DAColor.gold.opacity(0.28), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, horizontalContentInset)
            .padding(.vertical, verticalContentInset)
        }
    }

    private func enableBattleCameraIfAvailable() {
        guard isBattleScene, realitySceneID != nil, !isInputSuspended,
              !isRestartLoading, !isDefeatPanelVisible, !showsDamageOrder,
              gameSession.battleState?.phase != .defeat,
              gameSession.battleState?.phase != .victory else { return }
        // Loading/replacing a room clears controller state. Reassert the active
        // battle's policy after readiness and before the shared drag/pinch begins.
        realityController.setBattleCameraInteractionEnabled(true)
    }

    private func battleCameraInteractionSurface(viewportSize: CGSize, inputFrame: CGRect) -> some View {
        Color.clear
            .contentShape(BattleCameraHitRegion(inputFrame: inputFrame), eoFill: true)
            .simultaneousGesture(battleCameraLookGesture(viewportSize: viewportSize, inputFrame: inputFrame))
            .simultaneousGesture(
                MagnifyGesture(minimumScaleDelta: 0.01)
                    .onChanged { value in
                        guard !isInputSuspended, !showsDamageOrder, !gameSession.isCombatPresentationActive else { return }
                        if !isCameraZooming {
                            isCameraZooming = true
                            isCameraLooking = false
                            cameraLookTranslationOrigin = nil
                            enableBattleCameraIfAvailable()
                            realityController.beginBattleCameraZoom()
                        }
                        realityController.updateBattleCameraZoom(
                            magnification: value.magnification
                        )
                    }
                    .onEnded { _ in
                        isCameraZooming = false
                    }
            )
            .accessibilityHidden(true)
    }

    private func battleCameraLookGesture(viewportSize: CGSize, inputFrame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard isBattleScene, realitySceneID != nil,
                      !isInputSuspended, !gameSession.isCombatPresentationActive,
                      detailedSpell == nil, !showsFirstTurnBriefing, !showsDamageOrder,
                      gameSession.battleState?.phase != .defeat,
                      !isCameraZooming,
                      CGRect(origin: .zero, size: viewportSize).contains(value.startLocation),
                      !inputFrame.contains(value.startLocation) else { return }
                if !isCameraLooking {
                    isCameraLooking = true
                    cameraLookTranslationOrigin = .zero
                    enableBattleCameraIfAvailable()
                    realityController.beginBattleCameraLook()
                }
                let origin = cameraLookTranslationOrigin ?? .zero
                realityController.updateBattleCameraLook(
                    translation: CGSize(width: value.translation.width - origin.width,
                                        height: value.translation.height - origin.height),
                    viewportSize: viewportSize
                )
            }
            .onEnded { _ in
                isCameraLooking = false
                cameraLookTranslationOrigin = nil
            }
    }

    private var battleCameraResetButton: some View {
        Button {
            isCameraLooking = false
            isCameraZooming = false
            cameraLookTranslationOrigin = nil
            withAnimation(.easeOut(duration: appSettings.reducedMotion ? 0 : 0.18)) {
                realityController.resetBattleCamera(animated: !appSettings.reducedMotion)
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "viewfinder")
                Text("기본 시점")
            }
            .font(.system(size: 13, weight: .semibold, design: .serif))
            .foregroundStyle(DAColor.body)
            .padding(.horizontal, 13)
            .frame(height: 38)
            .background(Color.black.opacity(0.76))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .stroke(DAColor.gold.opacity(0.72), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.55), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("전투 카메라 기본 시점으로 복귀")
        .accessibilityHint("전투가 시작될 때의 카메라 시점으로 돌아갑니다")
    }

    @ViewBuilder
    private func glyphInputPanel(_ presentation: BattleUIPresentation) -> some View {
        if let spell = presentation.selectedSpell {
            let options = spell.usesAutomaticEffectTarget ? [] : (gameSession.battleState?.availableEffectTargets(for: spell) ?? [])
            let selectedOption = options.first { $0.id == selectedEffectTarget }
            VStack(spacing: 6) {
                if !options.isEmpty {
                    Menu {
                        ForEach(options) { option in
                            Button("\(option.title) · \(option.detail)") {
                                selectedEffectTarget = option.id
                            }
                        }
                    } label: {
                        HStack {
                            Text(selectedOption.map { "대상: \($0.title)" } ?? "대상을 선택하세요")
                            Spacer()
                            Image(systemName: "chevron.down")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DAColor.gold)
                        .padding(10)
                        .background(.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .disabled(presentation.phase != .playerTurn)
                }
            GlyphCastingPanel(
                spell: spell,
                inputPreference: appSettings.inputPreference,
                availableMana: presentation.resources.mana,
                availableStrokes: presentation.resources.strokes,
                erasureZones: presentation.activeErasureZones,
                showsResourceHeader: false,
                surfaceOpacity: 0.76,
                usesBattleArtwork: true,
                inputFeedbackMode: .battle,
                onResourcePreviewChanged: { mana, strokes in
                    realityController.noteInteractiveWork()
                    previewMana = mana
                    previewStrokes = strokes
                },
                onCast: { submission in
                    gameSession.send(.castSpell(
                        spell: spell.id,
                        strokes: submission.strokes,
                        inputMethod: submission.inputMethod,
                        target: selectedOption?.id
                    ))
                }
            )
            .disabled(
                presentation.phase != .playerTurn
                    || showsFirstTurnBriefing || showsDamageOrder || detailedSpell != nil || isRestartLoading
                    || (!options.isEmpty && selectedOption == nil)
            )
            .tutorialTarget("battle.input")
            }

        }
    }

    private func inputPanelX(
        availableWidth: CGFloat,
        panelWidth: CGFloat
    ) -> CGFloat {
        let edgeInset: CGFloat = 16
        switch appSettings.drawingPadPosition {
        case .left:
            return (panelWidth / 2) + edgeInset
        case .right:
            return availableWidth - (panelWidth / 2) - edgeInset
        }
    }

    private func enemyStage(_ presentation: BattleUIPresentation) -> some View {
        ZStack {
            if usesFallbackEnemySymbol {
                stageGrid
            }

            VStack(spacing: 8) {
                if usesFallbackEnemySymbol {
                    ZStack {
                        Image(systemName: enemySymbol)
                            .font(.system(size: 104, weight: .thin))
                            .foregroundStyle(Color.purple.opacity(0.18))
                            .offset(x: -7, y: 4)
                        Image(systemName: enemySymbol)
                            .font(.system(size: 104, weight: .thin))
                            .foregroundStyle(.white.opacity(0.82))
                            .shadow(color: .purple.opacity(0.85), radius: enemyHitFlash ? 28 : 12)
                            .scaleEffect(enemyHitFlash ? 1.08 : 1)
                    }
                } else {
                    Spacer(minLength: 74)
                }
            }
        }
        .background(usesFallbackEnemySymbol ? Color.black.opacity(0.28) : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DAColor.gold.opacity(0.22))
                .frame(height: 1)
        }
    }

    @ViewBuilder
    private func intentTutorialTarget(in proxy: GeometryProxy, stageHeight: CGFloat) -> some View {
        if realitySceneID != nil {
            let focusWidth = min(440, max(300, proxy.size.width * 0.42))
            let focusHeight = max(320, stageHeight - 96)

            Color.clear
                .frame(width: focusWidth, height: focusHeight)
                .position(
                    x: proxy.size.width / 2,
                    y: 64 + (focusHeight / 2)
                )
                .tutorialTarget("battle.intent-symbol")
                .allowsHitTesting(false)
        } else if usesFallbackEnemySymbol {
            Color.clear
                .frame(width: 126, height: 126)
                .position(x: proxy.size.width / 2, y: 108)
                .tutorialTarget("battle.intent-symbol")
                .allowsHitTesting(false)
        }
    }

    private func spellBar(
        _ presentation: BattleUIPresentation,
        layout: BattleFooterLayout
    ) -> some View {
        HStack(alignment: .bottom, spacing: layout.columnSpacing) {
            Group {
                let step = RecordsBattleGuide.currentStep(in: gameSession.progress, battle: gameSession.battleState)
                if step == .battleInput || step == .battleLogAndEndTurn {
                    recordsActionGuide(endingTurn: step == .battleLogAndEndTurn)
                } else {
                    battleLogPanel(presentation)
                }
            }
            .frame(width: layout.logWidth, height: layout.cardSize.height)
            .tutorialTarget("battle.log")

            VStack(alignment: .leading, spacing: BattleFooterLayout.rowSpacing) {
                battleResourceBar(presentation)
                    .frame(height: BattleFooterLayout.resourceHeight)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BattleFooterLayout.cardSpacing) {
                        ForEach(presentation.spells) { spellState in
                            spellCard(spellState, size: layout.cardSize)
                        }
                    }
                }
                .frame(height: layout.cardSize.height)
            }
            .frame(width: layout.handWidth)
            .tutorialTarget("battle.resources-and-spells")

            turnEndControl(presentation)
                .frame(width: layout.turnWidth, alignment: .bottomTrailing)
                .tutorialTarget("battle.turn-end")
        }
    }

    private func recordsActionGuide(endingTurn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(endingTurn ? "턴 종료하기" : "주문 하나 그리기")
                .font(.headline)
                .foregroundStyle(DAColor.gold)
                .accessibilityAddTraits(.isHeader)
            Text(endingTurn ? "오른쪽의 턴 종료를 눌러 관리자에게 차례를 넘기세요."
                            : "입력판에서 선택한 주문의 문양을 따라 그리고 시전을 누르세요.")
                .font(.subheadline)
                .foregroundStyle(DAColor.body)
                .fixedSize(horizontal: false, vertical: true)
            Button("건너뛰기") { gameSession.send(.skipTutorial(.recordsBattleBasics)) }
                .font(.caption)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(DAColor.panel)
        .overlay { Rectangle().stroke(DAColor.gold.opacity(0.48), lineWidth: 1) }
    }

    private func battleResourceBar(_ presentation: BattleUIPresentation) -> some View {
        let maximumMana = max(presentation.resources.maximumMana, 1)
        let displayedMana = previewMana ?? presentation.resources.mana
        let displayedStrokes = previewStrokes ?? presentation.resources.strokes
        let manaRatio = min(max(displayedMana / maximumMana, 0), 1)

        return HStack(spacing: 10) {
            Text("마나 \(Int((manaRatio * 100).rounded()))%")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(DAColor.magicGlow)

            manaMeter(ratio: manaRatio)
                .frame(maxWidth: .infinity)
                .frame(height: 18)

            Text(resourceSummary(presentation, strokes: displayedStrokes))
                .font(.caption.monospacedDigit())
                .foregroundStyle(DAColor.body.opacity(0.84))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .background(DAColor.card.opacity(0.9))
        .overlay {
            Rectangle()
                .stroke(DAColor.gold.opacity(0.28), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func manaMeter(ratio: Double) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let markerWidth: CGFloat = 3
            let fillWidth = width * ratio
            let markerX = min(
                max(fillWidth - (markerWidth / 2), 0),
                max(width - markerWidth, 0)
            )

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.white.opacity(0.07))

                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [DAColor.magic.opacity(0.72), DAColor.magicGlow],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: fillWidth)
                    .clipShape(RoundedRectangle(cornerRadius: 2))

                ForEach(1..<4, id: \.self) { division in
                    Rectangle()
                        .fill(Color.black.opacity(0.48))
                        .frame(width: 2, height: height)
                        .position(
                            x: width * CGFloat(division) / 4,
                            y: height / 2
                        )
                }

                Rectangle()
                    .fill(Color.white)
                    .frame(width: markerWidth, height: height)
                    .offset(x: markerX)
                    .shadow(color: .white.opacity(0.75), radius: 2)

                RoundedRectangle(cornerRadius: 2)
                    .stroke(DAColor.gold.opacity(0.38), lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .animation(.easeOut(duration: 0.24), value: ratio)
        }
    }

    private func resourceSummary(
        _ presentation: BattleUIPresentation,
        strokes: Int
    ) -> String {
        let strokeSummary = "잔여 획 \(strokes) / \(presentation.resources.maximumStrokes)"
        guard let selectedSpell = presentation.selectedSpell else { return strokeSummary }
        return "\(strokeSummary) · \(selectedSpell.name)"
    }

    private func turnEndControl(_ presentation: BattleUIPresentation) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            Text("손패 \(presentation.spells.count) · 남은 획 \(presentation.resources.strokes)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(DAColor.secondary)

            Button {
                gameFeedback.playInterface(.confirm, settings: appSettings.settings)
                gameSession.send(.finishTurn)
            } label: {
                Text("턴 종료")
                    .font(.system(size: 18, weight: .semibold, design: .serif))
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
            }
            .buttonStyle(BattleTurnEndButtonStyle())
            .disabled(presentation.phase != .playerTurn || gameSession.battleState?.expansion.needsSealChoice == true)
            .accessibilityHint("현재 봉인관 차례를 종료합니다")
        }
    }

    private func battleLogPanel(_ presentation: BattleUIPresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("전투 기록")
                .font(.system(size: 15, weight: .semibold, design: .serif))
                .foregroundStyle(DAColor.body)

            Rectangle()
                .fill(DAColor.gold.opacity(0.32))
                .frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if presentation.recentLogEntries.isEmpty {
                            Text("· 전투 기록 대기")
                                .foregroundStyle(DAColor.secondary)
                        } else {
                            ForEach(
                                Array(presentation.recentLogEntries.enumerated()),
                                id: \.offset
                            ) { index, entry in
                                Text("· \(entry)")
                                    .foregroundStyle(logColor(for: entry))
                                    .lineLimit(1)
                                    .id(index)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .mask(alignment: .top) {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: presentation.recentLogEntries.count > 5
                                ? [.clear, .black]
                                : [.black, .black],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 14)

                        Color.black
                    }
                }
                .gameplayScrollHint()
                .onAppear {
                    scrollBattleLogToLatest(presentation.recentLogEntries, proxy: proxy)
                }
                .onChange(of: presentation.recentLogEntries.count) { _, _ in
                    scrollBattleLogToLatest(presentation.recentLogEntries, proxy: proxy)
                }
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .background { Image("BattleLogPanelFrame").resizable() }
        .clipped()
        .accessibilityElement(children: .combine)
    }

    private func logColor(for entry: String) -> Color {
        if entry.contains("피해") || entry.contains("취소") || entry.contains("거부") {
            return DAColor.attack.opacity(0.95)
        }
        if entry.contains("방벽") {
            return DAColor.defense.opacity(0.95)
        }
        return DAColor.body.opacity(0.86)
    }

    private func spellCard(_ state: BattleUISpellState, size: CGSize) -> some View {
        let spell = state.spell
        let width = size.width
        let sealedTurns = gameSession.battleState?.remainingSealTurns(for: spell.id)

        return ZStack {
            Image(spell.battleCardFrameAssetName)
                .resizable()
                .saturation(sealedTurns == nil ? 1 : 0.35)

            if let overlayAssetName = state.visualState.overlayAssetName {
                Image(overlayAssetName)
                    .resizable()
            }

            if sealedTurns != nil {
                SpellSealChainsOverlay()
            }

            VStack(spacing: 3) {
                Spacer(minLength: 0)

                ZStack {
                    SpellGlyphPreview(spell: spell)
                        .opacity(sealedTurns == nil ? 1 : 0.38)
                    if sealedTurns != nil {
                        SpellSealVisualOverlay()
                    }
                }
                .frame(maxWidth: width * 0.43, maxHeight: width * 0.35)

                Text(spell.name)
                    .font(.system(size: 14, weight: .semibold, design: .serif))
                    .foregroundStyle(DAColor.body)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)

                Text(spell.battleEffectRangeTitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(DAColor.body.opacity(0.9))
                    .lineLimit(3)
                    .minimumScaleFactor(0.86)

                Text("\(spell.requiredStrokes)획")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(DAColor.body.opacity(0.82))
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 7)
            .padding(.top, width * 0.27)
            .padding(.bottom, width * 0.08)
            .frame(width: width, height: size.height)
            .background(sealedTurns == nil ? Color.clear : Color.black.opacity(0.45))

            VStack {
                HStack {
                    Spacer()
                    Image(spell.battleScrollBadgeAssetName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: sealedTurns == nil ? width * 0.26 : 22,
                               height: sealedTurns == nil ? width * 0.26 : 22)
                        .clipShape(Circle())
                        .overlay {
                            Circle()
                                .stroke(DAColor.gold.opacity(0.7), lineWidth: 1)
                        }
                        .accessibilityLabel(spell.battleScrollTierTitle)
                }
                Spacer()
            }
            .padding(sealedTurns == nil ? 10 : 6)
        }
        .frame(width: width, height: size.height)
        .overlay {
            if let battle = gameSession.battleState, battle.phase != .victory, battle.phase != .defeat {
                if sealedTurns == nil, spell.category == .attack, battle.expansion.playerAttackWeakening != nil {
                    RoundedRectangle(cornerRadius: 8).stroke(.purple.opacity(0.65), style: StrokeStyle(lineWidth: 2, dash: [6,4]))
                        .allowsHitTesting(false)
                } else if sealedTurns == nil, spell.category == .attack, battle.expansion.chainAttackBonus > 0 {
                    RoundedRectangle(cornerRadius: 8).stroke(.orange.opacity(0.65), lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if let sealedTurns {
                SpellSealTurnBadge(turns: sealedTurns)
                    .frame(width: max(44, width - 38))
                    .padding(.leading, 6).padding(.top, 8)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    updateSpellCardPress(spell, translation: value.translation)
                }
                .onEnded { _ in
                    finishSpellCardPress(spell, canSelect: state.canInteract)
                }
        )
        .accessibilityLabel(
            "\(spell.name), \(spell.battleScrollTierTitle), "
                + "\(spell.battleEffectRangeTitle), \(spell.requiredStrokes)획"
        )
        .accessibilityValue(sealedTurns.map { "봉인 \($0)턴 남음, 시전 불가" } ?? "")
        .accessibilityHint("길게 누르면 주문 상세 정보를 표시합니다")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if state.canInteract {
                selectSpellFromUser(spell.id)
            }
        }
    }

    private func updateSpellCardPress(_ spell: SpellDefinition, translation: CGSize) {
        let distance = hypot(translation.width, translation.height)

        if distance > 24 {
            detailPressWasCancelled = true
            detailPressTask?.cancel()
            if detailedSpell?.id == spell.id {
                gameFeedback.playInterface(.back, settings: appSettings.settings)
                detailedSpell = nil
            }
            return
        }

        guard pressedSpellID == nil else { return }
        pressedSpellID = spell.id
        detailPressWasCancelled = false
        detailPressTask?.cancel()
        detailPressTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled,
                  pressedSpellID == spell.id,
                  !detailPressWasCancelled else { return }
            gameFeedback.trigger(
                .recordOpened,
                settings: appSettings.settings,
                includesHaptic: false
            )
            withAnimation(.easeOut(duration: 0.16)) {
                detailedSpell = spell
            }
        }
    }

    private func finishSpellCardPress(_ spell: SpellDefinition, canSelect: Bool) {
        let showedDetails = detailedSpell?.id == spell.id
        let shouldSelect = !showedDetails && !detailPressWasCancelled && canSelect

        detailPressTask?.cancel()
        detailPressTask = nil
        pressedSpellID = nil
        detailPressWasCancelled = false

        if showedDetails {
            gameFeedback.playInterface(.back, settings: appSettings.settings)
            withAnimation(.easeOut(duration: 0.14)) {
                detailedSpell = nil
            }
        } else if shouldSelect {
            selectSpellFromUser(spell.id)
        }
    }

    private func selectSpellFromUser(_ spellID: SpellID) {
        gameFeedback.playInterface(.select, settings: appSettings.settings)
        selectedSpellID = spellID
        selectedEffectTarget = nil
    }

    private func spellDetailOverlay(_ spell: SpellDefinition) -> some View {
        GeometryReader { proxy in
            let panelWidth = min(760, proxy.size.width * 0.58, max(1, proxy.size.height - 16) / 0.75)
            let panelHeight = panelWidth * 0.75

            ZStack {
                Color.black.opacity(0.42)
                    .ignoresSafeArea()

                ZStack {
                    Image("BattleSpellDetailPanel")
                        .resizable()
                        .scaledToFit()

                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(spell.name)
                            .font(.system(size: 26, weight: .semibold, design: .serif))
                            .foregroundStyle(DAColor.body)
                            .fixedSize(horizontal: true, vertical: false)

                        Text("\(spell.battleCategoryTitle) 주문 · \(spell.battleScrollTierTitle) · \(spell.requiredStrokes)획")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DAColor.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)

                        Spacer(minLength: 0)
                    }
                    .frame(width: panelWidth * 0.86, height: panelHeight * 0.12, alignment: .leading)
                    .position(x: panelWidth * 0.50, y: panelHeight * 0.135)

                    SpellGlyphPreview(spell: spell)
                        .frame(width: panelWidth * 0.20, height: panelHeight * 0.25)
                        .position(x: panelWidth * 0.228, y: panelHeight * 0.46)

                    VStack(spacing: 0) {
                        spellDetailRow(
                            spell.battleDetailEffectTitle,
                            spell.battleDetailEffectValue
                        )
                        spellDetailRow("기준 마나", "약 \(Int(spell.recommendedMana.rounded()))%")
                        spellDetailRow("필요 획", "\(spell.requiredStrokes)")
                        spellDetailRow("구현 난이도", spell.battleDifficultyTitle)
                        spellDetailRow("필수 핵심점", spell.battleRequiredPointTitle)
                        spellDetailRow("허용 오차", spell.battleToleranceTitle)
                    }
                    .frame(width: panelWidth * 0.50, height: panelHeight * 0.35)
                    .position(x: panelWidth * 0.66, y: panelHeight * 0.465)

                    Text(spell.battleDetailDescription)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DAColor.body.opacity(0.9))
                        .lineLimit(4)
                        .minimumScaleFactor(0.8)
                        .frame(width: panelWidth * 0.86, height: panelHeight * 0.15, alignment: .leading)
                        .position(x: panelWidth * 0.50, y: panelHeight * 0.755)

                    HStack {
                        Text(SpellCatalog.metadata(for: spell.id).acquisitionLabel)
                        Spacer(minLength: 8)
                        Text("누르는 동안 상세 표시 · 손을 떼면 닫힘")
                    }
                        .font(.caption)
                        .foregroundStyle(DAColor.secondary.opacity(0.86))
                        .frame(width: panelWidth * 0.82, alignment: .trailing)
                        .position(x: panelWidth * 0.50, y: panelHeight * 0.87)
                }
                .frame(width: panelWidth, height: panelHeight)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(spell.name) 주문 상세 정보")
    }

    private func spellDetailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(DAColor.secondary)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(DAColor.body)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .minimumScaleFactor(0.72)
        }
        .font(.system(size: 15, weight: .medium).monospacedDigit())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 4)
        .offset(y: -14)
    }

    private var encounterStandby: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("층 관리자 전투 절차를 준비 중입니다")
                .font(.headline)
            Button("전투 시작") {
                gameFeedback.playInterface(.confirm, settings: appSettings.settings)
                startEncounterIfNeeded()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var battleBackground: some View {
        LinearGradient(
            colors: [
                DAColor.background,
                DAColor.panel,
                Color.black
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    private func presentation(for battle: BattleState) -> BattleUIPresentation {
        let spellStates = availableSpells(in: battle).map { spell in
            let isAffordable = spell.requiredStrokes <= battle.resources.remainingStrokes
            let isPermitted = isSpellPermitted(spell, battle: battle)
            return BattleUISpellState(
                spell: spell,
                isSelected: selectedSpellID == spell.id,
                isAffordable: isAffordable,
                isPermitted: isPermitted,
                canInteract: battle.phase == .playerTurn && !gameSession.isCombatPresentationActive
                    && isAffordable && isPermitted
            )
        }

        return BattleUIPresentation(
            phase: battle.phase,
            turnNumber: battle.turnNumber,
            player: BattleUICombatantState(battle.player),
            enemy: BattleUICombatantState(battle.enemy),
            resources: BattleUIResourceState(
                mana: battle.resources.remainingMana,
                maximumMana: battle.resources.maximumMana,
                strokes: battle.resources.remainingStrokes,
                maximumStrokes: battle.resources.maximumStrokes
            ),
            currentEnemyIntent: battle.currentEnemyIntent,
            activeErasureZones: battle.activeErasureZones,
            castsThisTurn: battle.castsThisTurn,
            spells: spellStates,
            recentLogEntries: battleLogEntries
        )
    }

    private func appendBattleLog(_ events: [DemoSessionEvent], sequence: UInt64) {
        guard lastLoggedEventSequence != sequence else { return }
        lastLoggedEventSequence = sequence

        let beginsNewBattle = events.contains { event in
            guard case let .combat(combatEvent) = event else { return false }
            guard case .battleStarted = combatEvent else { return false }
            return true
        }
        if beginsNewBattle {
            battleLogEntries.removeAll(keepingCapacity: true)
        }

        let newEntries = events.compactMap(combatLogEntry)
        guard !newEntries.isEmpty else { return }

        battleLogEntries.append(contentsOf: newEntries)
        if battleLogEntries.count > 50 {
            battleLogEntries.removeFirst(battleLogEntries.count - 50)
        }
    }

    private func scrollBattleLogToLatest(
        _ entries: [String],
        proxy: ScrollViewProxy
    ) {
        guard let lastIndex = entries.indices.last else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(lastIndex, anchor: .bottom)
        }
    }

    private func combatLogEntry(for event: DemoSessionEvent) -> String? {
        guard case let .combat(event) = event else { return nil }
        switch event {
        case let .turnStarted(number, intent):
            return "TURN \(number) · \(intent.name) 예고"
        case let .spellResolved(spell, grade):
            return "\(SpellCatalog.spell(spell).name) · \(gradeTitle(grade))"
        case let .spellRejected(spell, reason):
            return "\(SpellCatalog.spell(spell).name) · \(failureTitle(reason))"
        case let .resourcesChanged(mana, strokes):
            return "마나 \(Int(mana.rounded())) · 남은 획 \(strokes)"
        case let .damageApplied(target, amount, _):
            return target == .player ? "플레이어 피해 \(amount)" : "관리자 피해 \(amount)"
        case let .normalBarrierChanged(target, amount):
            return target == .player ? "플레이어 방벽 \(amount)" : "관리자 방벽 \(amount)"
        case let .absoluteBarrierChanged(_, charges):
            return "절대 방벽 \(charges)회"
        case .attackNegatedByAbsoluteBarrier:
            return "절대 방벽으로 공격 무효화"
        case .erasureZoneAdded:
            return "말소 구역 발생"
        case let .enemyActionStarted(action):
            return "관리자 행동 · \(action.name)"
        case .enemyActionCancelled:
            return "관리자 행동 취소"
        case .scheduledDamageExecuted:
            return nil // The accompanying expansion message already describes execution.
        case .battleStarted:
            return "전투 개시"
        case .victory:
            return "관리자 무력화"
        case .defeat:
            return "하강 봉인 절차 중단"
        case let .healingApplied(amount, _):
            return "생명력 회복 \(amount)"
        case let .expansionChanged(message):
            return message
        }
    }

    private var stageGrid: some View {
        Canvas { context, size in
            var path = Path()
            for column in 0...12 {
                let x = size.width * CGFloat(column) / 12
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for row in 0...5 {
                let y = size.height * CGFloat(row) / 5
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(.white.opacity(0.035)), lineWidth: 1)
        }
        .background(Color.black.opacity(0.28))
    }

    private func showEnemyAction(_ text: String) {
        enemyActionTask?.cancel()
        enemyActionText = text
        enemyActionTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            animate(.easeOut(duration: 0.2)) { enemyActionText = nil }
        }
    }

    private func startEncounterIfNeeded() {
        guard gameSession.battleState == nil, isBattleScene else { return }
        gameSession.send(.startEncounter)
    }

    private func sealChoiceOverlay(_ battle: BattleState) -> some View {
        BattleSealChoiceView(battle: battle) { id in
            gameSession.send(.chooseCardSeal(id))
            selectAvailableSpell()
        }
        .id("\(encounterIdentity)-seal-\(battle.turnNumber)")
    }

    private func selectAvailableSpell() {
        guard let battle = gameSession.battleState else {
            selectedSpellID = nil
            return
        }
        if let selectedSpellID,
           battle.learnedSpells.contains(selectedSpellID),
           SpellCatalog.spell(selectedSpellID).requiredStrokes <= battle.resources.remainingStrokes,
           isSpellPermitted(SpellCatalog.spell(selectedSpellID), battle: battle) {
            return
        }
        selectedSpellID = availableSpells(in: battle).first(where: {
            $0.requiredStrokes <= battle.resources.remainingStrokes
                && isSpellPermitted($0, battle: battle)
        })?.id
    }

    private func autoFinishPlayerTurnIfNeeded() {
        guard !gameSession.isCombatPresentationActive else { return }
        guard let battle = gameSession.battleState else { return }
        guard battle.phase == .playerTurn else { return }
        guard !battle.expansion.needsSealChoice else { return }
        guard availableSpells(in: battle).contains(where: {
            $0.requiredStrokes <= battle.resources.remainingStrokes
                && isSpellPermitted($0, battle: battle)
        }) == false else { return }
        gameSession.send(.finishTurn)
    }

    private func availableSpells(in battle: BattleState) -> [SpellDefinition] {
        (battle.expansion.equippedSpells ?? SpellID.allCases)
            .filter(battle.learnedSpells.contains)
            .map(SpellCatalog.spell)
    }

    private func present(_ events: [DemoSessionEvent]) {
        if realitySceneID != nil {
            realityController.presentCombat(
                events: events,
                battleState: gameSession.battleState,
                reducedMotion: appSettings.reducedMotion,
                enemyActionPresentation: gameSession.currentEnemyActionPresentation,
                onProjectileLaunch: {
                    gameFeedback.playProjectileLaunch(settings: appSettings.settings)
                },
                onProjectileImpact: {
                    gameFeedback.playProjectileImpact(settings: appSettings.settings)
                    pulseEnemy()
                }
            )
        }
        var enemyWasHit = false
        var playerWasHit = false
        var playerBarrierWasHit = false
        var strongAttack = enemyAttackIsStrong
        var absoluteGuard = false
        var receivedDamage = 0
        var banner: (String, Color)?
        var bannerIsEnemy = false

        for event in events {
            guard case let .combat(battleEvent) = event else { continue }
            switch battleEvent {
            case let .damageApplied(target, amount, _):
                switch target {
                case .player:
                    playerWasHit = playerWasHit || amount > 0
                    receivedDamage += amount
                case .enemy:
                    enemyWasHit = amount > 0
                }
            case let .spellResolved(_, grade):
                if isObservationBattle { didExperienceAbsoluteBarrier = true }
                banner = (gradeTitle(grade), gradeColor(grade))
            case let .spellRejected(_, reason):
                banner = (failureTitle(reason), .red)
            case let .attackNegatedByAbsoluteBarrier(target):
                if case .player = target {
                    absoluteGuard = true
                    banner = ("절대 방벽으로 무효화", .yellow)
                } else {
                    banner = ("관리자의 절대 방벽", .yellow)
                    bannerIsEnemy = true
                    didExperienceAbsoluteBarrier = true
                }
            case let .normalBarrierChanged(target, amount):
                if case .player = target,
                   gameSession.battleState?.phase == .resolvingEnemyAction || gameSession.battleState?.phase == .defeat {
                    playerBarrierWasHit = true
                    banner = (amount > 0 ? "방벽 방어" : "방벽 파괴", .cyan)
                } else if case .enemy = target, amount > 0 {
                    banner = (isExpansionBattle ? "교정 방벽 전개" : "문서 방벽 전개", .cyan)
                    bannerIsEnemy = true
                }
            case .erasureZoneAdded:
                banner = ("말소 구역 발생", .red)
            case let .enemyActionStarted(action):
                strongAttack = (gameSession.currentEnemyActionPresentation
                    ?? EnemyActionPresentation(action: action, state: gameSession.battleState)).attackStrength ?? false
                enemyAttackIsStrong = strongAttack
                enemyActionArtwork = action.statusArtworkID
                showEnemyAction(action.name)
            default:
                break
            }
        }

        if enemyWasHit, realitySceneID == nil { pulseEnemy() }
        if playerWasHit {
            pulsePlayer(strong: strongAttack)
            banner = ("피격 −\(receivedDamage)", .red)
            bannerIsEnemy = false
        } else if absoluteGuard || playerBarrierWasHit {
            pulsePlayerGuard(absolute: absoluteGuard)
        }
        if realitySceneID != nil, playerWasHit || playerBarrierWasHit || absoluteGuard {
            realityController.playStrongAttackCameraImpact(
                guarded: !playerWasHit,
                reducedMotion: appSettings.reducedMotion,
                strong: strongAttack
            )
        }
        if let banner { feedbackIsEnemy = bannerIsEnemy; showFeedback(banner.0, color: banner.1) }
    }

    private func pulseEnemy() {
        enemyPulseTask?.cancel()
        animate(.easeOut(duration: 0.12)) { enemyHitFlash = true }
        enemyPulseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            animate(.easeIn(duration: 0.2)) { enemyHitFlash = false }
        }
    }

    private func pulsePlayer(strong: Bool) {
        playerPulseTask?.cancel()
        animate(.easeOut(duration: 0.08)) {
            playerGuardFlash = .none
            playerHitFlash = true
            strongAttackFlash = strong
        }
        playerPulseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(strong ? 420 : 260))
            guard !Task.isCancelled else { return }
            animate(.easeIn(duration: 0.2)) {
                playerHitFlash = false
                strongAttackFlash = false
            }
        }
    }

    private var impactColor: Color {
        switch playerGuardFlash {
        case .none: .red
        case .general: .cyan
        case .absolute: .yellow
        }
    }

    private func pulsePlayerGuard(absolute: Bool) {
        playerPulseTask?.cancel()
        animate(.easeOut(duration: 0.08)) {
            playerHitFlash = false
            strongAttackFlash = false
            playerGuardFlash = absolute ? .absolute : .general
        }
        playerPulseTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            animate(.easeOut(duration: 0.20)) { playerGuardFlash = .none }
        }
    }

    private func synchronizePresentationSuspension() {
        gameSession.setCombatPresentationSuspended(isInputSuspended || showsDamageOrder || absoluteBarrierGuide != nil)
        realityController.setActorMotionSuspended(isInputSuspended || showsDamageOrder || absoluteBarrierGuide != nil)
    }

    private func showFeedback(_ text: String, color: Color) {
        feedbackTask?.cancel()
        animate(.spring(response: 0.24)) {
            feedbackText = text
            feedbackColor = color
        }
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            animate(.easeOut(duration: 0.2)) { feedbackText = nil }
        }
    }

    private func animate(
        _ animation: Animation,
        changes: () -> Void
    ) {
        if appSettings.reducedMotion {
            changes()
        } else {
            withAnimation(animation, changes)
        }
    }

    private var isBattleScene: Bool {
        if isExpansionBattle { return true }
        return switch gameSession.progress.currentScene {
        case .floor9RecordsBattle, .floor8ResidualBattle, .floor8AdministratorBattle:
            true
        default:
            false
        }
    }

    private var realitySceneID: FloorSceneID? {
        gameSession.presentation.floorSceneID
    }

    private var isExpansionBattle: Bool {
        gameSession.progress.expansion?.stage.isBattle == true
    }

    private var usesFallbackEnemySymbol: Bool {
        realitySceneID == nil && !isExpansionBattle
    }

    private var encounterIdentity: String {
        if let expansion = gameSession.progress.expansion, expansion.stage.isBattle {
            return "expansion-\(expansion.floorNumber)-\(expansion.residualIndex)-\(expansion.stage.rawValue)"
        }
        return gameSession.progress.currentScene.rawValue
    }

    private var isRecordsBattle: Bool {
        !isExpansionBattle && gameSession.progress.currentScene == .floor9RecordsBattle
    }

    private var isResidualBattle: Bool {
        !isExpansionBattle && gameSession.progress.currentScene == .floor8ResidualBattle
    }

    private var isObservationBattle: Bool {
        !isExpansionBattle && gameSession.progress.currentScene == .floor8AdministratorBattle
    }

    private var shouldShowFirstTurnBriefing: Bool {
        isResidualBattle || isObservationBattle
    }

    @ViewBuilder
    private var battleBriefing: some View {
        if isResidualBattle {
            residualBriefing
        } else if isObservationBattle {
            observationBriefing
        } else {
            firstTurnBriefing
        }
    }

    private var firstTurnBriefing: some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                Label("9층 전투 절차", systemImage: "exclamationmark.shield.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.purple)

                briefingRow(
                    icon: "eye.fill",
                    title: "관리자의 다음 행동을 먼저 확인",
                    detail: "공격이 예고되면 피해를 감수할지, 턴을 어떻게 사용할지 결정한다."
                )
                briefingRow(
                    icon: "scribble.variable",
                    title: "마나는 남은 선의 길이",
                    detail: "문양을 그리는 동안 실시간으로 줄며, 우회하거나 길게 그릴수록 더 소모된다."
                )
                briefingRow(
                    icon: "pencil.and.outline",
                    title: "이번 턴은 2획",
                    detail: "현재의 1획 공격 주문은 한 턴에 두 번까지 조합할 수 있다."
                )

                Button("전투 시작") {
                    gameFeedback.playInterface(.confirm, settings: appSettings.settings)
                    withAnimation(.easeOut(duration: 0.2)) {
                        showsFirstTurnBriefing = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .frame(maxWidth: .infinity)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .background(Color(red: 0.035, green: 0.04, blue: 0.055))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.purple.opacity(0.35), lineWidth: 1)
            }
        }
    }

    private func briefingRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .frame(width: 28)
                .foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var defeatOverlay: some View {
        GeometryReader { proxy in
            let panelWidth = min(760, proxy.size.width * 0.58, max(1, proxy.size.height - 16) / 0.75)
            let panelHeight = panelWidth * (2.0 / 3.0)
            let retryButtonWidth = panelWidth * 0.7
            let retryButtonHeight = panelHeight * 0.19
            let retryIconCenterXRatio = 326.5 / 1_774.0
            let retryLabelCenterXRatio = (0.24 + 0.96) / 2.0

            ZStack {
                Color.black.opacity(0.68)
                    .ignoresSafeArea()

                ZStack {
                    Image("BattleDefeatPanel")
                        .resizable()
                        .scaledToFit()
                        .frame(width: panelWidth, height: panelHeight)

                    Image("BattleDefeatSeal")
                        .resizable()
                        .scaledToFit()
                        .frame(width: panelWidth * 0.37, height: panelWidth * 0.37)
                        .position(
                            x: panelWidth * 0.5,
                            y: panelHeight * 0.085
                        )
                        .shadow(color: .black.opacity(0.66), radius: 12, y: 6)

                    Image("BattleDefeatTitle")
                        .resizable()
                        .scaledToFill()
                        .frame(width: panelWidth * 0.64, height: panelHeight * 0.13)
                        .clipped()
                        .position(
                            x: panelWidth * 0.5,
                            y: panelHeight * 0.345
                        )

                    Rectangle()
                        .fill(DAColor.gold.opacity(0.42))
                        .frame(width: panelWidth * 0.67, height: 1)
                        .position(
                            x: panelWidth * 0.5,
                            y: panelHeight * 0.43
                        )

                    Text("생체 반응이 한계치 아래로 감소했습니다.")
                        .font(.system(size: 17, weight: .semibold, design: .serif))
                        .foregroundStyle(DAColor.attack)
                        .position(
                            x: panelWidth * 0.5,
                            y: panelHeight * 0.495
                        )

                    Text("전투 진입 직전의 기록으로 복원하여 다시 시작합니다.")
                        .font(.system(size: 14, weight: .medium, design: .serif))
                        .foregroundStyle(DAColor.body.opacity(0.86))
                        .position(
                            x: panelWidth * 0.5,
                            y: panelHeight * 0.56
                        )

                    Button {
                        restartDefeatedBattle()
                    } label: {
                        ZStack {
                            Image("BattleDefeatRetryButton")
                                .resizable()
                                .scaledToFill()
                                .frame(
                                    width: retryButtonWidth,
                                    height: retryButtonHeight
                                )
                                .clipped()

                            Image("BattleDefeatRetryIcon")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 56, height: 56)
                                .position(
                                    x: retryButtonWidth * retryIconCenterXRatio,
                                    y: retryButtonHeight * 0.5
                                )

                            Text("전투 재시작")
                                .font(.system(size: 24, weight: .semibold, design: .serif))
                                .foregroundStyle(DAColor.body)
                                .position(
                                    x: retryButtonWidth * retryLabelCenterXRatio - 15,
                                    y: retryButtonHeight * 0.5
                                )
                        }
                        .frame(width: retryButtonWidth, height: retryButtonHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("전투 재시작")
                    .accessibilityHint("전투 진입 직전 상태로 복원합니다")
                    .position(
                        x: panelWidth * 0.5,
                        y: panelHeight * 0.73
                    )
                }
                .frame(width: panelWidth, height: panelHeight)
                .shadow(color: .black.opacity(0.78), radius: 22, y: 10)
            }
        }
    }

    private func updateDefeatPresentation(for phase: BattlePhase?) {
        // Finish the lethal strike and recoil before dropping the player's camera.
        guard !gameSession.isCombatPresentationActive else { return }
        guard phase == .defeat else {
            let wasPresentingDefeat = defeatPresentationTask != nil || isDefeatPanelVisible
            defeatPresentationTask?.cancel()
            defeatPresentationTask = nil
            if isDefeatPanelVisible {
                withAnimation(.easeOut(duration: 0.16)) {
                    isDefeatPanelVisible = false
                }
            }
            if wasPresentingDefeat,
               isBattleScene,
               realitySceneID != nil,
               !isRestartLoading {
                realityController.resetBattleCamera(animated: false)
                realityController.setBattleCameraInteractionEnabled(true)
            }
            return
        }

        guard defeatPresentationTask == nil,
              !isDefeatPanelVisible else { return }

        enemyPulseTask?.cancel()
        playerPulseTask?.cancel()
        feedbackTask?.cancel()
        detailPressTask?.cancel()
        enemyActionTask?.cancel()
        enemyActionText = nil
        clearTransientBattleEffects()
        detailedSpell = nil
        feedbackText = nil
        showsFirstTurnBriefing = false
        isCameraLooking = false
        isCameraZooming = false
        cameraLookTranslationOrigin = nil
        if realitySceneID == nil {
            isDefeatPanelVisible = true
            return
        }
        realityController.setBattleCameraInteractionEnabled(false)

        defeatPresentationTask = Task { @MainActor in
            defer { defeatPresentationTask = nil }
            await realityController.playBattleDefeatCamera(
                reducedMotion: appSettings.reducedMotion
            )
            guard !Task.isCancelled,
                  gameSession.battleState?.phase == .defeat else { return }
            withAnimation(.easeOut(duration: appSettings.reducedMotion ? 0 : 0.24)) {
                isDefeatPanelVisible = true
            }
        }
    }

    private func restartDefeatedBattle() {
        guard !isRestartLoading else { return }
        gameFeedback.playInterface(.confirm, settings: appSettings.settings)
        onRestartBattle()
    }

    private func clearTransientBattleEffects() {
        enemyHitFlash = false
        playerHitFlash = false
        strongAttackFlash = false
        playerGuardFlash = .none
        enemyAttackIsStrong = false
    }

    private var residualBriefing: some View {
        briefingOverlay(
            title: "관측 잔류체 대응",
            accent: .cyan,
            rows: [
                ("shield.fill", "훈련 방벽 20 유지", "보호 절차실에서 만든 방벽이 이번 전투의 첫 피해를 먼저 막는다."),
                ("scope", "강공격은 한 턴 전에 예고", "초점 고정이 보이면 다음 집속 파편에 대비할 수 있다."),
                ("pencil.and.outline", "공격과 방어를 같은 턴에 조합", "1획 공격과 1획 방어를 선택해 2획 안에서 대응한다.")
            ]
        )
    }

    private var observationBriefing: some View {
        briefingOverlay(
            title: "관측 관리자 절대 차폐",
            accent: .yellow,
            rows: [
                ("shield.checkered", "절대 방벽 1회", "방벽이 유지되는 동안 공격과 부가 효과가 전부 무효화된다."),
                ("sparkles", "먼저 공격 효과를 확인", "공격 주문을 한 번 시전해 절대 방벽의 차단 규칙을 직접 확인한다."),
                ("lock.open.fill", "체험 후 봉인 해제", "차단을 확인하면 봉인 해제 카드가 활성화된다.")
            ]
        )
    }

    private func briefingOverlay(
        title: String,
        accent: Color,
        rows: [(String, String, String)]
    ) -> some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                Label(title, systemImage: "exclamationmark.shield.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(accent)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    briefingRow(icon: row.0, title: row.1, detail: row.2)
                }
                Button("전투 시작") {
                    gameFeedback.playInterface(.confirm, settings: appSettings.settings)
                    withAnimation(.easeOut(duration: 0.2)) {
                        showsFirstTurnBriefing = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .frame(maxWidth: .infinity)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .background(Color(red: 0.035, green: 0.04, blue: 0.055))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(accent.opacity(0.35), lineWidth: 1)
            }
        }
    }

    private var absoluteBarrierGuide: ExpansionCombatGuide? {
        guard isObservationBattle, let battle = gameSession.battleState,
              battle.phase == .playerTurn, !gameSession.isCombatPresentationActive,
              battle.enemy.absoluteBarrierCharges > 0,
              !gameSession.progress.loadoutTutorials.contains(.absoluteBarrierRelease),
              didExperienceAbsoluteBarrier || battle.turnNumber > 1 || !battle.castsThisTurn.isEmpty else { return nil }
        return .init(flag: .absoluteBarrierRelease, title: "절대 방벽을 해제할 수 있습니다",
                     detail: "금빛 절대 방벽은 공격을 막습니다. 봉인 해제 마법을 사용해 방벽을 걷어낸 뒤 공격하세요.")
    }

    private func isSpellPermitted(_ spell: SpellDefinition, battle: BattleState) -> Bool {
        guard battle.spellUnavailabilityReason(for: spell) == nil else { return false }
        if isObservationBattle, spell.id == .sealRelease {
            return battle.enemy.absoluteBarrierCharges > 0
                && (didExperienceAbsoluteBarrier || battle.turnNumber > 1 || !battle.castsThisTurn.isEmpty
                    || gameSession.progress.loadoutTutorials.contains(.absoluteBarrierRelease))
        }
        return true
    }

    private var enemySymbol: String {
        switch gameSession.progress.currentScene {
        case .floor8ResidualBattle: "eye.trianglebadge.exclamationmark"
        case .floor8AdministratorBattle: "eye.circle.fill"
        default: "person.text.rectangle.fill"
        }
    }

    private func spellSymbol(_ category: SpellCategory) -> String {
        switch category {
        case .attack: "sparkles"
        case .defense: "shield.fill"
        case .dispel: "lock.open.fill"
        case .debuff: "sparkle.magnifyingglass"
        }
    }

    private func spellColor(_ category: SpellCategory) -> Color {
        switch category {
        case .attack: DAColor.attack
        case .defense: DAColor.defense
        case .dispel: DAColor.dispel
        case .debuff: DAColor.debuff
        }
    }

    private func categoryTitle(_ category: SpellCategory) -> String {
        switch category {
        case .attack: "공격"
        case .defense: "방어"
        case .dispel: "해제"
        case .debuff: "디버프"
        }
    }

    private func gradeTitle(_ grade: CastingGrade) -> String {
        switch grade {
        case .perfect: "완전 시전"
        case .precise: "정밀 시전"
        case .approved: "승인 시전"
        case .incomplete: "불완전 시전"
        case .rejected: "시전 거부"
        }
    }

    private func gradeColor(_ grade: CastingGrade) -> Color {
        switch grade {
        case .perfect: .white
        case .precise: .purple
        case .approved: .cyan
        case .incomplete: .orange
        case .rejected: .red
        }
    }

    private func failureTitle(_ failure: CastingFailure) -> String {
        switch failure {
        case .noInput: "문양 없음"
        case .wrongStrokeCount: "획 불일치"
        case .invalidStart: "시작점 오류"
        case .missingRequiredNode: "필수 지점 누락"
        case .invalidEnd: "종료점 오류"
        case .missingCrossing: "교차점 누락"
        case .manaDepleted: "마나 고갈"
        case .incompleteGlyph: "문양 불완전"
        }
    }
    #if DEBUG
    /// Uses the isolated preview save and real session commands; never alters a player's save.
    @MainActor private func runBarrierGuideDiagnostics() async {
        guard ExpansionPreviewSupport.loadoutFloor == 8 else { return }
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BarrierGuideDiagnostics")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var rows: [[String: Any]] = []
        func record(_ stage: String) {
            let battle = gameSession.battleState
            rows.append(["stage": stage, "guideVisible": absoluteBarrierGuide != nil,
                "sealPermitted": battle.map { isSpellPermitted(SpellCatalog.sealRelease, battle: $0) } ?? false,
                "charges": battle?.enemy.absoluteBarrierCharges ?? -1,
                "tutorialRecorded": gameSession.progress.loadoutTutorials.contains(.absoluteBarrierRelease)])
            try? JSONSerialization.data(withJSONObject: ["stage": stage, "rows": rows], options: [.prettyPrinted, .sortedKeys])
                .write(to: directory.appendingPathComponent("report.json"), options: .atomic)
        }
        func cast(_ id: SpellID) {
            let spell = SpellCatalog.spell(id)
            gameSession.send(.castSpell(spell: id, strokes: spell.glyph.strokes.map {
                DrawnStroke(points: $0.referencePath)
            }, inputMethod: .pencil))
        }
        showsFirstTurnBriefing = false
        let start = Date()
        while !realityController.isReady(sceneID: .floor08AdministratorObservatory, cameraPreset: .battle),
              Date().timeIntervalSince(start) < 40 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .seconds(2))
        record("initial-disabled")
        try? await Task.sleep(for: .seconds(3))
        cast(.afterglowErasure)
        let attack = Date()
        while absoluteBarrierGuide == nil, Date().timeIntervalSince(attack) < 12 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        record("after-first-action")
        try? await Task.sleep(for: .seconds(3))
        gameSession.send(.markLoadoutTutorial(.absoluteBarrierRelease))
        selectAvailableSpell()
        record("guide-confirmed")
        try? await Task.sleep(for: .seconds(3))
        cast(.sealRelease)
        let release = Date()
        while gameSession.isCombatPresentationActive, Date().timeIntervalSince(release) < 12 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .seconds(2))
        record("released-disabled")
    }
    #endif

}
